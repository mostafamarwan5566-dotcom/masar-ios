import Foundation
import WebKit

struct ExtensionInjectionPlan {
    let extensionIds: Set<String>
    let scripts: [WKUserScript]
}

struct BackgroundDescriptor {
    let path: String
    let virtualFile: (mime: String, data: Data)?
}

enum ExtensionScriptBuilder {
    private static var cachedShim: String?
    /// Optional override used by the macOS WebKit test harness.
    static var shimOverrideSource: String?

    static func shimTemplate() -> String {
        if let override = shimOverrideSource { return override }
        if let cached = cachedShim { return cached }
        var template = ""
        if let url = Bundle.main.url(forResource: "ext-shim", withExtension: "js", subdirectory: "js"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            template = text
        } else if let res = Bundle.main.resourceURL {
            let direct = res.appendingPathComponent("js/ext-shim.js")
            if let text = try? String(contentsOf: direct, encoding: .utf8) {
                template = text
            }
        }
        cachedShim = template
        return template
    }

    static func shimSource(manager: ExtensionManager, ext: InstalledExtension, context: String) -> String {
        let config: [String: Any] = [
            "id": ext.id,
            "context": context,
            "manifest": ext.manifest.jsonObject(),
        ]
        let json = masarJSONString(config) ?? "{}"
        return "window.__masarExtConfig = \(json);\n" + shimTemplate()
    }

    static func plan(for url: URL, manager: ExtensionManager, worldFor: (String) -> WKContentWorld) -> ExtensionInjectionPlan {
        var ids: Set<String> = []
        var scripts: [WKUserScript] = []

        for ext in manager.enabledExtensions() {
            var matchedSpecs: [ContentScriptSpec] = []
            for spec in ext.manifest.contentScripts {
                let patterns = spec.matches.compactMap { MatchPattern($0) }
                guard !patterns.isEmpty else { continue }
                guard MatchPattern.matchesAny(url, patterns: patterns) else { continue }
                let excludes = spec.excludeMatches.compactMap { MatchPattern($0) }
                if MatchPattern.matchesAny(url, patterns: excludes) { continue }
                matchedSpecs.append(spec)
            }
            guard !matchedSpecs.isEmpty else { continue }

            let world = worldFor(ext.id)
            let anyAllFrames = matchedSpecs.contains { $0.allFrames }
            let shim = shimSource(manager: manager, ext: ext, context: "content")
            scripts.append(WKUserScript(
                source: shim,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: !anyAllFrames,
                in: world
            ))

            for spec in matchedSpecs {
                let timing = injectionTime(for: spec.runAt)
                let frameOnly = !spec.allFrames

                let jsSource = spec.js
                    .compactMap { manager.readTextFile(for: ext, relativePath: $0) }
                    .joined(separator: "\n;\n")
                if !jsSource.isEmpty {
                    scripts.append(WKUserScript(source: jsSource, injectionTime: timing, forMainFrameOnly: frameOnly, in: world))
                }

                if !spec.css.isEmpty {
                    let css = spec.css
                        .compactMap { manager.readTextFile(for: ext, relativePath: $0) }
                        .joined(separator: "\n")
                    if !css.isEmpty {
                        let literal = masarJSONLiteral(css)
                        let wrapper = """
                        (function(){try{var inject=function(){try{var s=document.createElement('style');s.setAttribute('data-masar-ext','\(ext.id)');s.textContent=\(literal);(document.head||document.documentElement).appendChild(s);}catch(e){}};if(document.documentElement){inject();}else{document.addEventListener('DOMContentLoaded',inject,{once:true});}}catch(e){}})();
                        """
                        scripts.append(WKUserScript(source: wrapper, injectionTime: timing, forMainFrameOnly: frameOnly, in: world))
                    }
                }
            }
            ids.insert(ext.id)
        }

        return ExtensionInjectionPlan(extensionIds: ids, scripts: scripts)
    }

    static func injectionTime(for runAt: String) -> WKUserScriptInjectionTime {
        switch runAt.lowercased() {
        case "document_start": return .atDocumentStart
        case "document_end": return .atDocumentEnd
        default: return .atDocumentEnd
        }
    }

    static func backgroundDescriptor(for ext: InstalledExtension, manager: ExtensionManager) -> BackgroundDescriptor? {
        if let page = ext.manifest.backgroundPage, !page.isEmpty {
            return BackgroundDescriptor(path: page, virtualFile: nil)
        }
        guard !ext.manifest.backgroundScripts.isEmpty else { return nil }
        var combined = ""
        for rel in ext.manifest.backgroundScripts {
            if let source = manager.readTextFile(for: ext, relativePath: rel) {
                combined += inlineImportScripts(source, ext: ext, manager: manager, depth: 0) + "\n;\n"
            }
        }
        let escaped = combined.replacingOccurrences(of: "</script", with: "<\\/script", options: .caseInsensitive)
        let title = ext.manifest.name.replacingOccurrences(of: "<", with: "&lt;")
        let html = """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>\(title)</title></head>
        <body><script>
        \(escaped)
        </script></body></html>
        """
        let data = Data(html.utf8)
        return BackgroundDescriptor(
            path: "__masar_background__.html",
            virtualFile: ("text/html; charset=utf-8", data)
        )
    }

    static func inlineImportScripts(_ source: String, ext: InstalledExtension, manager: ExtensionManager, depth: Int) -> String {
        guard depth < 5, source.contains("importScripts"),
              let regex = try? NSRegularExpression(pattern: #"importScripts\s*\(\s*['"]([^'"]+)['"]\s*\)"#) else {
            return source
        }
        let ns = source as NSString
        let matches = regex.matches(in: source, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return source }
        var result = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let rel = ns.substring(with: match.range(at: 1))
            if let imported = manager.readTextFile(for: ext, relativePath: rel) {
                result += "\n" + inlineImportScripts(imported, ext: ext, manager: manager, depth: depth + 1) + "\n"
            }
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            result += ns.substring(from: cursor)
        }
        return result
    }
}
