import CryptoKit
import Foundation

enum ExtensionImportError: LocalizedError {
    case noManifest(String)
    case unzipFailed(String)
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .noManifest(let detail):
            return "مفيش ملف manifest.json جوه الإضافة المختارة." + (detail.isEmpty ? "" : "\n\(detail)")
        case .unzipFailed(let detail):
            return "مقدرتش أفك ضغط ملف الإضافة." + (detail.isEmpty ? "" : "\n\(detail)")
        case .copyFailed:
            return "مقدرتش أنسخ ملفات الإضافة."
        }
    }
}

/// Manages the on-disk extension library (Application Support/Masar/Extensions)
/// and user settings. WebKit's `WKWebExtension` runtime is hosted by
/// `BrowserController`.
final class ExtensionManager: ObservableObject {
    static let shared = ExtensionManager()

    @Published private(set) var extensions: [InstalledExtension] = []

    private let fm = FileManager.default
    private let defaults = UserDefaults.standard

    let baseDirectory: URL

    var extensionsDirectory: URL { baseDirectory.appendingPathComponent("Extensions", isDirectory: true) }

    private static let bundledFlagKey = "masar.didInstallBundledValeria"
    static let bundledValeriaKey = "bundled:valeria-card-scraper"

    private init() {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        baseDirectory = support.appendingPathComponent("Masar", isDirectory: true)
        try? fm.createDirectory(at: extensionsDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Identity

    static func extensionId(forKey key: String) -> String {
        // Stable, Chrome-like 32-character identifier (a-p) derived from SHA-256.
        let digest = SHA256.hash(data: Data(key.utf8))
        let alphabet = Array("abcdefghijklmnop")
        var out = ""
        for byte in digest.prefix(16) {
            out.append(alphabet[Int(byte >> 4)])
            out.append(alphabet[Int(byte & 0x0F)])
        }
        return out
    }

    var bundledValeriaId: String {
        ExtensionManager.extensionId(forKey: ExtensionManager.bundledValeriaKey)
    }

    // MARK: - Loading

    func reloadFromDisk() {
        var found: [InstalledExtension] = []
        let dirs = (try? fm.contentsOfDirectory(at: extensionsDirectory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for dir in dirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let parsed = try? ExtensionManifest.parse(data: data, fallbackName: dir.lastPathComponent) else {
                continue
            }
            let manifest = ExtensionManager.localizedManifest(parsed, in: dir)
            let id = dir.lastPathComponent
            let isBundled = id == bundledValeriaId
            let enabled = defaults.object(forKey: enabledKey(id)) as? Bool ?? true
            found.append(InstalledExtension(
                id: id,
                directory: dir,
                manifest: manifest,
                isBundled: isBundled,
                enabled: enabled
            ))
        }
        found.sort { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
        extensions = found
    }

    private func enabledKey(_ id: String) -> String { "masar.extensions.enabled.\(id)" }

    /// Resolves `__MSG_key__` placeholders used by localized Chrome manifests.
    private static func localizedManifest(_ manifest: ExtensionManifest, in directory: URL) -> ExtensionManifest {
        let needs = manifest.name.contains("__MSG_") || manifest.description.contains("__MSG_") || (manifest.popupTitle?.contains("__MSG_") ?? false)
        guard needs else { return manifest }
        let fm = FileManager.default
        let localesDir = directory.appendingPathComponent("_locales", isDirectory: true)
        var locale = manifest.defaultLocale
        if locale == nil || locale?.isEmpty == true {
            let available = (try? fm.contentsOfDirectory(atPath: localesDir.path)) ?? []
            locale = available.contains("en") ? "en" : available.sorted().first
        }
        guard let chosen = locale else { return manifest }
        let messagesURL = localesDir.appendingPathComponent(chosen).appendingPathComponent("messages.json")
        guard let data = try? Data(contentsOf: messagesURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return manifest
        }
        var map: [String: String] = [:]
        for (key, value) in dict {
            if let entry = value as? [String: Any], let message = entry["message"] as? String {
                map[key.lowercased()] = message
            }
        }
        func resolve(_ text: String) -> String {
            guard text.contains("__MSG_"), let regex = try? NSRegularExpression(pattern: "__MSG_([A-Za-z0-9_@]+)__", options: [.caseInsensitive]) else {
                return text
            }
            var out = text
            let matches = regex.matches(in: out, range: NSRange(location: 0, length: (out as NSString).length))
            for match in matches.reversed() {
                let ns = out as NSString
                let key = ns.substring(with: match.range(at: 1)).lowercased()
                if let value = map[key] {
                    out = ns.replacingCharacters(in: match.range, with: value)
                }
            }
            return out
        }
        var result = manifest
        result.name = resolve(manifest.name)
        result.description = resolve(manifest.description)
        if let title = manifest.popupTitle {
            result.popupTitle = resolve(title)
        }
        return result
    }

    // MARK: - Bundled sample extension

    private func bundledValeriaSource() -> URL? {
        if let url = Bundle.main.url(forResource: "valeria-card-scraper", withExtension: nil, subdirectory: "BundledExtensions") {
            return url
        }
        if let res = Bundle.main.resourceURL {
            let direct = res.appendingPathComponent("BundledExtensions/valeria-card-scraper", isDirectory: true)
            if fm.fileExists(atPath: direct.path) { return direct }
        }
        return nil
    }

    func installBundledValeriaIfNeeded() {
        guard !defaults.bool(forKey: ExtensionManager.bundledFlagKey) else { return }
        defaults.set(true, forKey: ExtensionManager.bundledFlagKey)
        _ = installBundledValeria(force: true)
    }

    @discardableResult
    func installBundledValeria(force: Bool = false) -> InstalledExtension? {
        let id = bundledValeriaId
        let dest = extensionsDirectory.appendingPathComponent(id, isDirectory: true)
        if !force, let existing = installedExtension(withId: id) {
            return existing
        }
        guard let source = bundledValeriaSource() else { return nil }
        if fm.fileExists(atPath: dest.path) {
            try? fm.removeItem(at: dest)
        }
        do {
            try fm.copyItem(at: source, to: dest)
        } catch {
            return nil
        }
        defaults.set(true, forKey: enabledKey(id))
        reloadFromDisk()
        return installedExtension(withId: id)
    }

    // MARK: - Importing

    func importExtension(from sourceURL: URL) throws -> InstalledExtension {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let tempDir = fm.temporaryDirectory.appendingPathComponent("masar-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        var notes: [String] = []
        let sourceIsDirectory = isDirectoryURL(sourceURL)
        var foundRoot: URL?

        if sourceIsDirectory {
            foundRoot = findManifestDirectory(in: sourceURL, depth: 3)
            if foundRoot == nil {
                let children = visibleChildren(of: sourceURL)
                notes.append("المجلد المختار «\(sourceURL.lastPathComponent)» مفيش فيه manifest.json — المحتويات: \(describe(children))")
                // The system picker (asCopy) can wrap picked files in a temporary folder.
                if children.count == 1, let only = children.first, !isDirectoryURL(only) {
                    if only.lastPathComponent.lowercased() != "manifest.json" {
                        foundRoot = try unzipToManifestRoot(zipURL: only, tempDir: tempDir, notes: &notes)
                    }
                }
            }
        } else {
            if sourceURL.lastPathComponent.lowercased() == "manifest.json" {
                throw ExtensionImportError.noManifest("اختر ملف .zip أو مجلد الإضافة نفسه، مش manifest.json لوحده.")
            }
            foundRoot = try unzipToManifestRoot(zipURL: sourceURL, tempDir: tempDir, notes: &notes)
        }

        guard let root = foundRoot else {
            throw ExtensionImportError.noManifest(notes.joined(separator: "\n"))
        }

        let manifestData = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        _ = try ExtensionManifest.parse(data: manifestData, fallbackName: root.lastPathComponent)

        let id = ExtensionManager.extensionId(forKey: "imported:" + UUID().uuidString)
        let dest = extensionsDirectory.appendingPathComponent(id, isDirectory: true)
        do {
            try fm.copyItem(at: root, to: dest)
        } catch {
            throw ExtensionImportError.copyFailed
        }
        defaults.set(true, forKey: enabledKey(id))
        reloadFromDisk()
        guard let installed = installedExtension(withId: id) else {
            throw ExtensionImportError.copyFailed
        }
        return installed
    }

    private func isDirectoryURL(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            return isDirectory.boolValue
        }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    private func visibleChildren(of directory: URL) -> [URL] {
        let children = (try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return children.filter { url in
            let name = url.lastPathComponent
            return name != "__MACOSX" && !name.hasPrefix(".") && name != ".DS_Store"
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func findManifestDirectory(in directory: URL, depth: Int) -> URL? {
        if fm.fileExists(atPath: directory.appendingPathComponent("manifest.json").path) {
            return directory
        }
        guard depth > 0 else { return nil }
        for child in visibleChildren(of: directory) where isDirectoryURL(child) {
            if let found = findManifestDirectory(in: child, depth: depth - 1) {
                return found
            }
        }
        return nil
    }

    private func unzipToManifestRoot(zipURL: URL, tempDir: URL, notes: inout [String]) throws -> URL? {
        let unzipDir = tempDir.appendingPathComponent("unzipped-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        do {
            try ZipExtractor.extract(zipURL: zipURL, to: unzipDir)
        } catch {
            throw ExtensionImportError.unzipFailed("الملف المختار: «\(zipURL.lastPathComponent)» — تأكد إنه ملف ZIP صالح.")
        }
        if let found = findManifestDirectory(in: unzipDir, depth: 3) {
            return found
        }
        let children = visibleChildren(of: unzipDir)
        notes.append("الملف «\(zipURL.lastPathComponent)» اتفك لكن مفيش manifest.json في جذره — أول العناصر: \(describe(children))")
        return nil
    }

    private func describe(_ urls: [URL]) -> String {
        if urls.isEmpty { return "فاضي" }
        let names = urls.prefix(6).map { $0.lastPathComponent + (isDirectoryURL($0) ? "/" : "") }
        let suffix = urls.count > 6 ? " … (\(urls.count) عنصر)" : ""
        return names.joined(separator: "، ") + suffix
    }

    // MARK: - Mutations

    func installedExtension(withId id: String) -> InstalledExtension? {
        extensions.first { $0.id == id }
    }

    func enabledExtensions() -> [InstalledExtension] {
        extensions.filter { $0.enabled }
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        defaults.set(enabled, forKey: enabledKey(id))
        if let index = extensions.firstIndex(where: { $0.id == id }) {
            extensions[index].enabled = enabled
        }
    }

    func delete(id: String) {
        guard let ext = installedExtension(withId: id) else { return }
        try? fm.removeItem(at: ext.directory)
        defaults.removeObject(forKey: enabledKey(id))
        extensions.removeAll { $0.id == id }
    }

    // MARK: - Exporting

    enum ExportError: LocalizedError {
        case missing
        case empty
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .missing: return "الإضافة مش موجودة."
            case .empty: return "مجلد الإضافة فاضي."
            case .writeFailed(let detail): return "تعذّر إنشاء ملف التصدير: \(detail)"
            }
        }
    }

    /// Zips an installed extension so it can be shared/kept as a backup and
    /// imported again on any device.
    func exportExtension(id: String) throws -> URL {
        guard let ext = installedExtension(withId: id) else { throw ExportError.missing }
        let children = visibleChildren(of: ext.directory)
        guard !children.isEmpty else { throw ExportError.empty }
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let exportsDir = docs.appendingPathComponent("Exports", isDirectory: true)
        try? fm.createDirectory(at: exportsDir, withIntermediateDirectories: true)
        var base = ext.manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
        for bad in ["/", "\\", ":", "\0"] {
            base = base.replacingOccurrences(of: bad, with: "-")
        }
        if base.isEmpty { base = "extension" }
        let version = ext.manifest.version.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = version.isEmpty ? base : "\(base)-\(version)"
        let destination = DownloadManager.uniqueURL(in: exportsDir, name: "\(stem).zip")
        do {
            try ZipWriter.zip(items: children, to: destination, password: nil)
        } catch {
            try? fm.removeItem(at: destination)
            throw ExportError.writeFailed(error.localizedDescription)
        }
        return destination
    }
}
