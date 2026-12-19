import Foundation
import WebKit

/// Serves extension files (manifest, popup, scripts, icons) to WebKit through
/// `masar-ext://<extension-id>/<path>`.
final class ExtensionSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "masar-ext"

    weak var manager: ExtensionManager?
    var virtualFiles: [String: (mime: String, data: Data)] = [:]

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let extId = url.host, !extId.isEmpty else {
            fail(urlSchemeTask, status: 400, message: "Bad extension request")
            return
        }
        var path = url.path
        if path.hasPrefix("/") { path.removeFirst() }
        path = path.removingPercentEncoding ?? path
        if path.isEmpty { path = "manifest.json" }

        if let virtual = virtualFiles[path] {
            respond(urlSchemeTask, data: virtual.data, mime: virtual.mime)
            return
        }

        guard let manager = manager, let dir = manager.directoryURL(for: extId) else {
            fail(urlSchemeTask, status: 404, message: "Extension not found")
            return
        }
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains("..") else {
            fail(urlSchemeTask, status: 403, message: "Forbidden")
            return
        }
        let fileURL = parts.reduce(dir) { $0.appendingPathComponent($1) }.standardizedFileURL
        let root = dir.standardizedFileURL
        guard fileURL.path.hasPrefix(root.path + "/"),
              let data = try? Data(contentsOf: fileURL) else {
            fail(urlSchemeTask, status: 404, message: "Not found")
            return
        }
        respond(urlSchemeTask, data: data, mime: ExtensionSchemeHandler.mimeType(for: fileURL.pathExtension))
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func respond(_ task: WKURLSchemeTask, data: Data, mime: String) {
        let headers: [String: String] = [
            "Content-Type": mime,
            "Content-Length": "\(data.count)",
            "Cache-Control": "no-store",
            "Access-Control-Allow-Origin": "*",
            "Access-Control-Allow-Headers": "*",
        ]
        guard let url = task.request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func fail(_ task: WKURLSchemeTask, status: Int, message: String) {
        let data = Data(message.utf8)
        let headers: [String: String] = [
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
        ]
        guard let url = task.request.url,
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    static func mimeType(for pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "svg": return "image/svg+xml"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}
