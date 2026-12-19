import Foundation

struct InstalledExtension: Identifiable, Hashable {
    let id: String
    let directory: URL
    var manifest: ExtensionManifest
    var isBundled: Bool
    var enabled: Bool

    var iconURL: URL? {
        guard let path = manifest.bestIconPath else { return nil }
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let url = directory.appendingPathComponent(trimmed)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var popupTitle: String {
        if let title = manifest.popupTitle, !title.isEmpty { return title }
        return manifest.name
    }

    var popupPath: String? {
        guard let path = manifest.popupPath, !path.isEmpty else { return nil }
        return path
    }

    var hasAction: Bool {
        popupPath != nil || manifest.hasBackground
    }
}
