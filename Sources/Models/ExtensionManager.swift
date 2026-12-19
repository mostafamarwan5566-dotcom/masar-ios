import CryptoKit
import Foundation

enum ExtensionImportError: LocalizedError {
    case noManifest
    case unzipFailed
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .noManifest:
            return "مفيش ملف manifest.json جوه الإضافة المختارة."
        case .unzipFailed:
            return "مقدرتش أفك ضغط ملف الـ zip."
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
                  let manifest = try? ExtensionManifest.parse(data: data, fallbackName: dir.lastPathComponent) else {
                continue
            }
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

        let isDirectory = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let tempDir = fm.temporaryDirectory.appendingPathComponent("masar-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let root: URL
        if isDirectory {
            root = try locateExtensionRoot(in: sourceURL)
        } else {
            let unzipDir = tempDir.appendingPathComponent("unzipped", isDirectory: true)
            try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
            do {
                try ZipExtractor.extract(zipURL: sourceURL, to: unzipDir)
            } catch {
                throw ExtensionImportError.unzipFailed
            }
            root = try locateExtensionRoot(in: unzipDir)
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

    private func locateExtensionRoot(in directory: URL) throws -> URL {
        if fm.fileExists(atPath: directory.appendingPathComponent("manifest.json").path) {
            return directory
        }
        let children = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let folders = children.filter { url in
            let name = url.lastPathComponent
            if name == "__MACOSX" || name.hasPrefix(".") { return false }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir && fm.fileExists(atPath: url.appendingPathComponent("manifest.json").path)
        }
        if let first = folders.first {
            return first
        }
        throw ExtensionImportError.noManifest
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
}
