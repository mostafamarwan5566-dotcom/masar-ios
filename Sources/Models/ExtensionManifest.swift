import Foundation

enum ExtensionManifestError: LocalizedError {
    case invalidJSON
    case notAnObject
    case missingName

    var errorDescription: String? {
        switch self {
        case .invalidJSON: return "ملف manifest.json غير صالح (JSON غير سليم)."
        case .notAnObject: return "ملف manifest.json لازم يكون كائن JSON."
        case .missingName: return "ملف manifest.json ناقصه اسم الإضافة."
        }
    }
}

struct ContentScriptSpec: Codable, Hashable {
    var matches: [String]
    var excludeMatches: [String]
    var js: [String]
    var css: [String]
    var runAt: String
    var allFrames: Bool
}

struct ExtensionManifest: Codable, Hashable {
    var manifestVersion: Int
    var name: String
    var version: String
    var description: String
    var permissions: [String]
    var contentScripts: [ContentScriptSpec]
    var popupPath: String?
    var popupTitle: String?
    var backgroundScripts: [String]
    var backgroundPage: String?
    var optionsPath: String?
    var icons: [String: String]
    var defaultLocale: String?
    var messages: [String: String]

    var bestIconPath: String? {
        let sorted = icons.sorted { a, b in
            (Int(a.key) ?? 0) > (Int(b.key) ?? 0)
        }
        return sorted.first?.value
    }

    var hasBackground: Bool {
        backgroundPage != nil || !backgroundScripts.isEmpty
    }

    static func message(in directory: URL, relPath: String) -> String? {
        let trimmed = relPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.contains("..") else { return nil }
        let url = directory.appendingPathComponent(trimmed)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func parse(data: Data, fallbackName: String) throws -> ExtensionManifest {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw ExtensionManifestError.invalidJSON
        }
        guard let dict = root as? [String: Any] else {
            throw ExtensionManifestError.notAnObject
        }

        let manifestVersion = intValue(dict["manifest_version"]) ?? 2
        let rawName = stringValue(dict["name"]) ?? stringValue(dict["short_name"]) ?? fallbackName
        guard !rawName.isEmpty else {
            throw ExtensionManifestError.missingName
        }
        let version = stringValue(dict["version"]) ?? "0.0.0"
        let description = stringValue(dict["description"]) ?? ""
        let permissions = stringArray(dict["permissions"])

        var popupPath: String?
        var popupTitle: String?
        for key in ["action", "browser_action", "page_action"] {
            if let action = dict[key] as? [String: Any] {
                if popupPath == nil, let p = stringValue(action["default_popup"]) {
                    popupPath = p
                }
                if popupTitle == nil, let t = stringValue(action["default_title"]) {
                    popupTitle = t
                }
            }
        }

        var contentScripts: [ContentScriptSpec] = []
        if let list = dict["content_scripts"] as? [[String: Any]] {
            for raw in list {
                let matches = stringArray(raw["matches"])
                let js = stringArray(raw["js"])
                let css = stringArray(raw["css"])
                if matches.isEmpty || (js.isEmpty && css.isEmpty) { continue }
                let runAt = stringValue(raw["run_at"]) ?? "document_idle"
                let allFrames = boolValue(raw["all_frames"]) ?? false
                contentScripts.append(ContentScriptSpec(
                    matches: matches,
                    excludeMatches: stringArray(raw["exclude_matches"]),
                    js: js,
                    css: css,
                    runAt: runAt,
                    allFrames: allFrames
                ))
            }
        }

        var backgroundScripts: [String] = []
        var backgroundPage: String?
        if let background = dict["background"] as? [String: Any] {
            backgroundScripts = stringArray(background["scripts"])
            if let worker = stringValue(background["service_worker"]), !worker.isEmpty {
                backgroundScripts = [worker]
            }
            if let page = stringValue(background["page"]), !page.isEmpty {
                backgroundPage = page
            }
        }

        var optionsPath: String?
        if let page = stringValue(dict["options_page"]), !page.isEmpty {
            optionsPath = page
        }
        if let ui = dict["options_ui"] as? [String: Any], let page = stringValue(ui["page"]), !page.isEmpty {
            optionsPath = page
        }

        var icons: [String: String] = [:]
        if let rawIcons = dict["icons"] as? [String: Any] {
            for (key, value) in rawIcons {
                if let path = stringValue(value) {
                    icons[key] = path
                }
            }
        }

        let defaultLocale = stringValue(dict["default_locale"])

        return ExtensionManifest(
            manifestVersion: manifestVersion,
            name: rawName,
            version: version,
            description: description,
            permissions: permissions,
            contentScripts: contentScripts,
            popupPath: popupPath,
            popupTitle: popupTitle,
            backgroundScripts: backgroundScripts,
            backgroundPage: backgroundPage,
            optionsPath: optionsPath,
            icons: icons,
            defaultLocale: defaultLocale,
            messages: [:]
        )
    }

    func jsonObject() -> [String: Any] {
        var obj: [String: Any] = [
            "manifest_version": manifestVersion,
            "name": name,
            "version": version,
            "description": description,
            "permissions": permissions,
        ]
        if !contentScripts.isEmpty {
            obj["content_scripts"] = contentScripts.map { spec -> [String: Any] in
                [
                    "matches": spec.matches,
                    "exclude_matches": spec.excludeMatches,
                    "js": spec.js,
                    "css": spec.css,
                    "run_at": spec.runAt,
                    "all_frames": spec.allFrames,
                ]
            }
        }
        if popupPath != nil || popupTitle != nil {
            var action: [String: Any] = [:]
            if let popupPath = popupPath { action["default_popup"] = popupPath }
            if let popupTitle = popupTitle { action["default_title"] = popupTitle }
            obj["action"] = action
        }
        if backgroundPage != nil || !backgroundScripts.isEmpty {
            var background: [String: Any] = [:]
            if let page = backgroundPage { background["page"] = page }
            if !backgroundScripts.isEmpty { background["scripts"] = backgroundScripts }
            obj["background"] = background
        }
        if !messages.isEmpty {
            obj["__messages"] = messages
        }
        return obj
    }

    // MARK: - Flexible JSON helpers

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private static func stringArray(_ value: Any?) -> [String] {
        if let list = value as? [String] {
            return list.filter { !$0.isEmpty }
        }
        if let list = value as? [Any] {
            return list.compactMap { stringValue($0) }.filter { !$0.isEmpty }
        }
        if let single = stringValue(value), !single.isEmpty {
            return [single]
        }
        return []
    }
}
