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

final class ExtensionManager: ObservableObject {
    static let shared = ExtensionManager()

    @Published private(set) var extensions: [InstalledExtension] = []

    private let fm = FileManager.default
    private let defaults = UserDefaults.standard
    private var storageCache: [String: [String: Any]] = [:]

    let baseDirectory: URL

    var extensionsDirectory: URL { baseDirectory.appendingPathComponent("Extensions", isDirectory: true) }
    var storageDirectory: URL { baseDirectory.appendingPathComponent("Storage", isDirectory: true) }
    var downloadsDirectory: URL { documentsDirectory.appendingPathComponent("Downloads", isDirectory: true) }
    var documentsDirectory: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    private static let bundledFlagKey = "masar.didInstallBundledValeria"
    static let bundledValeriaKey = "bundled:valeria-card-scraper"

    private init() {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        baseDirectory = support.appendingPathComponent("Masar", isDirectory: true)
        try? fm.createDirectory(at: extensionsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Identity

    static func extensionId(forKey key: String) -> String {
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
            var enriched = manifest
            enriched.messages = loadMessages(in: dir, locale: manifest.defaultLocale)
            let isBundled = id == bundledValeriaId
            let enabled = defaults.object(forKey: enabledKey(id)) as? Bool ?? true
            found.append(InstalledExtension(
                id: id,
                directory: dir,
                manifest: enriched,
                isBundled: isBundled,
                enabled: enabled
            ))
        }
        found.sort { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
        extensions = found
    }

    private func enabledKey(_ id: String) -> String { "masar.extensions.enabled.\(id)" }

    private func loadMessages(in directory: URL, locale: String?) -> [String: String] {
        let localesDir = directory.appendingPathComponent("_locales", isDirectory: true)
        var localeName = locale
        if localeName == nil || localeName?.isEmpty == true {
            let available = (try? fm.contentsOfDirectory(atPath: localesDir.path)) ?? []
            if available.contains("en") {
                localeName = "en"
            } else {
                localeName = available.sorted().first
            }
        }
        guard let chosen = localeName, !chosen.isEmpty else { return [:] }
        let messagesURL = localesDir.appendingPathComponent(chosen).appendingPathComponent("messages.json")
        guard let data = try? Data(contentsOf: messagesURL),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        var out: [String: String] = [:]
        for (key, value) in dict {
            if let entry = value as? [String: Any], let message = entry["message"] as? String {
                out[key] = message
            }
        }
        return out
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
        guard let source = bundledValeriaSource() else { return nil }
        let id = bundledValeriaId
        let dest = extensionsDirectory.appendingPathComponent(id, isDirectory: true)
        if fm.fileExists(atPath: dest.path) {
            if let existing = installedExtension(withId: id) { return existing }
            try? fm.removeItem(at: dest)
        }
        do {
            try fm.copyItem(at: source, to: dest)
            let manifestData = try Data(contentsOf: dest.appendingPathComponent("manifest.json"))
            let manifest = try ExtensionManifest.parse(data: manifestData, fallbackName: "Valeria Card Market Scraper")
            defaults.set(true, forKey: enabledKey(id))
            reloadFromDisk()
            return installedExtension(withId: id) ?? InstalledExtension(id: id, directory: dest, manifest: manifest, isBundled: true, enabled: true)
        } catch {
            return nil
        }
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
        let manifest = try ExtensionManifest.parse(data: manifestData, fallbackName: root.lastPathComponent)

        let id = ExtensionManager.extensionId(forKey: "imported:" + UUID().uuidString)
        let dest = extensionsDirectory.appendingPathComponent(id, isDirectory: true)
        do {
            try fm.copyItem(at: root, to: dest)
        } catch {
            throw ExtensionImportError.copyFailed
        }
        defaults.set(true, forKey: enabledKey(id))
        storageCache.removeAll()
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

    func directoryURL(for id: String) -> URL? {
        guard let ext = installedExtension(withId: id) else { return nil }
        return ext.directory
    }

    func enabledExtension(withId id: String) -> InstalledExtension? {
        guard let ext = installedExtension(withId: id), ext.enabled else { return nil }
        return ext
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
        for area in ["local", "sync", "session"] {
            let url = storageFile(extId: id, area: area)
            try? fm.removeItem(at: url)
            storageCache.removeValue(forKey: storageCacheKey(extId: id, area: area))
        }
        defaults.removeObject(forKey: enabledKey(id))
        extensions.removeAll { $0.id == id }
    }

    // MARK: - Extension files

    func readTextFile(for ext: InstalledExtension, relativePath: String) -> String? {
        guard let url = fileURL(for: ext, relativePath: relativePath) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func fileURL(for ext: InstalledExtension, relativePath: String) -> URL? {
        var path = relativePath
        if let q = path.firstIndex(of: "?") { path = String(path[..<q]) }
        if let h = path.firstIndex(of: "#") { path = String(path[..<h]) }
        path = path.removingPercentEncoding ?? path
        while path.hasPrefix("/") { path.removeFirst() }
        let parts = path.split(separator: "/").map(String.init)
        if parts.isEmpty || parts.contains("..") { return nil }
        let url = parts.reduce(ext.directory) { $0.appendingPathComponent($1) }
        let standardized = url.standardizedFileURL
        let root = ext.directory.standardizedFileURL
        guard standardized.path == root.path || standardized.path.hasPrefix(root.path + "/") else { return nil }
        return standardized
    }

    // MARK: - Storage (chrome.storage)

    private func storageCacheKey(extId: String, area: String) -> String {
        "\(extId)|\(area)"
    }

    private func storageFile(extId: String, area: String) -> URL {
        storageDirectory.appendingPathComponent("\(extId)-\(area).json")
    }

    private func normalizedArea(_ area: String?) -> String {
        switch area ?? "local" {
        case "sync": return "sync"
        case "session": return "session"
        default: return "local"
        }
    }

    private func loadStorage(extId: String, area: String) -> [String: Any] {
        let key = storageCacheKey(extId: extId, area: area)
        if let cached = storageCache[key] { return cached }
        var dict: [String: Any] = [:]
        if let data = try? Data(contentsOf: storageFile(extId: extId, area: area)),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = obj
        }
        storageCache[key] = dict
        return dict
    }

    private func saveStorage(extId: String, area: String, dict: [String: Any]) {
        storageCache[storageCacheKey(extId: extId, area: area)] = dict
        if JSONSerialization.isValidJSONObject(dict),
           let data = try? JSONSerialization.data(withJSONObject: dict, options: []) {
            try? data.write(to: storageFile(extId: extId, area: area), options: .atomic)
        }
    }

    private static func jsonData(_ value: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject(["v": value]) else { return nil }
        return try? JSONSerialization.data(withJSONObject: ["v": value], options: [.sortedKeys])
    }

    private static func jsonEqual(_ a: Any?, _ b: Any?) -> Bool {
        if a == nil && b == nil { return true }
        guard let a = a, let b = b else { return false }
        guard let da = jsonData(a), let db = jsonData(b) else { return false }
        return da == db
    }

    private static func sanitizeJSONValue(_ value: Any) -> Any {
        if value is NSNull || value is String || value is NSNumber { return value }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                out[k] = sanitizeJSONValue(v)
            }
            return out
        }
        if let array = value as? [Any] {
            return array.map { sanitizeJSONValue($0) }
        }
        return String(describing: value)
    }

    func storageSnapshot(extId: String, area rawArea: String?, keys: [String]?) -> [String: Any] {
        let area = normalizedArea(rawArea)
        let dict = loadStorage(extId: extId, area: area)
        guard let keys = keys else { return dict }
        var out: [String: Any] = [:]
        for key in keys {
            if let value = dict[key] {
                out[key] = value
            }
        }
        return out
    }

    func storageSet(extId: String, area rawArea: String?, items: [String: Any]) -> [String: Any] {
        let area = normalizedArea(rawArea)
        var dict = loadStorage(extId: extId, area: area)
        var changes: [String: Any] = [:]
        for (key, rawValue) in items {
            let newValue = ExtensionManager.sanitizeJSONValue(rawValue)
            let oldValue = dict[key]
            if oldValue == nil || !ExtensionManager.jsonEqual(oldValue, newValue) {
                var change: [String: Any] = ["newValue": newValue]
                if let oldValue = oldValue {
                    change["oldValue"] = oldValue
                }
                changes[key] = change
                dict[key] = newValue
            }
        }
        if !changes.isEmpty {
            saveStorage(extId: extId, area: area, dict: dict)
        }
        return changes
    }

    func storageRemove(extId: String, area rawArea: String?, keys: [String]) -> [String: Any] {
        let area = normalizedArea(rawArea)
        var dict = loadStorage(extId: extId, area: area)
        var changes: [String: Any] = [:]
        for key in keys {
            if let oldValue = dict.removeValue(forKey: key) {
                changes[key] = ["oldValue": oldValue, "newValue": NSNull()]
            }
        }
        if !changes.isEmpty {
            saveStorage(extId: extId, area: area, dict: dict)
        }
        return changes
    }

    func storageClear(extId: String, area rawArea: String?) -> [String: Any] {
        let area = normalizedArea(rawArea)
        let dict = loadStorage(extId: extId, area: area)
        var changes: [String: Any] = [:]
        for (key, oldValue) in dict {
            changes[key] = ["oldValue": oldValue, "newValue": NSNull()]
        }
        if !changes.isEmpty {
            saveStorage(extId: extId, area: area, dict: [:])
        }
        return changes
    }

    // MARK: - Downloads

    func saveDownload(filename: String, base64: String) -> URL? {
        guard let data = Data(base64Encoded: base64, options: [.ignoreUnknownCharacters]) else { return nil }
        var name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        for bad in ["/", "\\", ":", ".."] {
            name = name.replacingOccurrences(of: bad, with: "_")
        }
        if name.isEmpty { name = "download-\(Int(Date().timeIntervalSince1970)).bin" }
        let safeName = String(name.prefix(150))
        let base = (safeName as NSString).deletingPathExtension
        let ext = (safeName as NSString).pathExtension
        var candidate = downloadsDirectory.appendingPathComponent(safeName)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = downloadsDirectory.appendingPathComponent(next)
            index += 1
        }
        do {
            try data.write(to: candidate, options: .atomic)
            return candidate
        } catch {
            return nil
        }
    }
}
