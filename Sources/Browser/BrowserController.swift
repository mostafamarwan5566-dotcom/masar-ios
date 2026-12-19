import Combine
import Foundation
import SwiftUI
import UIKit
import WebKit

final class PopupSession: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let extensionId: String
    let title: String
    let webView: WKWebView
    @Published var contentHeight: CGFloat = 420

    init(extensionId: String, title: String, webView: WKWebView) {
        self.extensionId = extensionId
        self.title = title
        self.webView = webView
    }
}

final class BackgroundRunner {
    let webView: WKWebView
    init(webView: WKWebView) {
        self.webView = webView
    }
}

struct BridgeFailure: Error {
    let message: String
    init(_ message: String) {
        self.message = message
    }
}

final class PendingMessage {
    let completion: (Result<Any?, BridgeFailure>) -> Void
    let timeout: DispatchWorkItem
    weak var webView: WKWebView?

    init(completion: @escaping (Result<Any?, BridgeFailure>) -> Void, timeout: DispatchWorkItem, webView: WKWebView?) {
        self.completion = completion
        self.timeout = timeout
        self.webView = webView
    }
}

final class BrowserController: NSObject, ObservableObject {
    let manager = ExtensionManager.shared

    @Published var tabs: [BrowserTab] = []
    @Published var selectedTabID: Int = 0
    @Published var isEditingAddress = false
    @Published var addressText = ""
    @Published var showTabSwitcher = false
    @Published var showExtensionsManager = false
    @Published var showExtensionMenu = false
    @Published var popupSession: PopupSession?
    @Published var toastMessage: String?
    @Published var extensionRevision = 0
    @Published var actionBadges: [String: String] = [:]

    private var nextTabID = 1
    private var tabCancellables: [Int: AnyCancellable] = [:]
    private var extensionWorlds: [String: WKContentWorld] = [:]
    private var pendingMessages: [String: PendingMessage] = [:]
    private var backgroundRunners: [String: BackgroundRunner] = [:]
    private var actionTitles: [String: String] = [:]
    private var toastWorkItem: DispatchWorkItem?

    override init() {
        super.init()
        manager.reloadFromDisk()
        manager.installBundledValeriaIfNeeded()
        manager.reloadFromDisk()
        reloadBackgroundExtensions()
        _ = newTab(select: true)
    }

    // MARK: - Tabs

    var currentTab: BrowserTab? {
        if let found = tabs.first(where: { $0.id == selectedTabID }) {
            return found
        }
        return tabs.first
    }

    func tab(for webView: WKWebView) -> BrowserTab? {
        tabs.first { $0.webView === webView }
    }

    @discardableResult
    func newTab(url: URL? = nil, select: Bool = true) -> BrowserTab {
        let config = makeConfiguration()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = true
        web.scrollView.keyboardDismissMode = .onDrag
        let tab = BrowserTab(id: nextTabID, webView: web)
        nextTabID += 1
        tabs.append(tab)
        tabCancellables[tab.id] = tab.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if select {
            selectedTabID = tab.id
        }
        if let url = url {
            navigate(tab: tab, to: url)
        }
        return tab
    }

    func closeTab(_ tab: BrowserTab) {
        let wasSelected = tab.id == selectedTabID
        let index = tabs.firstIndex(where: { $0.id == tab.id }) ?? 0
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.configuration.userContentController.removeAllUserScripts()
        resolvePendingMessages(forWebView: tab.webView, message: "The tab was closed.")
        tabs.removeAll { $0.id == tab.id }
        tabCancellables[tab.id] = nil
        if tabs.isEmpty {
            _ = newTab(select: true)
        } else if wasSelected {
            let newIndex = min(index, tabs.count - 1)
            selectedTabID = tabs[newIndex].id
        }
    }

    func selectTab(_ tab: BrowserTab) {
        selectedTabID = tab.id
        showTabSwitcher = false
    }

    func closeCurrentTab() {
        guard let tab = currentTab else { return }
        closeTab(tab)
    }

    func closeAllTabs() {
        let existing = tabs
        tabs = []
        for tab in existing {
            tab.webView.stopLoading()
            tab.webView.navigationDelegate = nil
            tab.webView.uiDelegate = nil
        }
        tabCancellables.removeAll()
        _ = newTab(select: true)
    }

    // MARK: - Navigation

    func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        let scheme = ExtensionSchemeHandler()
        scheme.manager = manager
        config.setURLSchemeHandler(scheme, forURLScheme: ExtensionSchemeHandler.scheme)
        return config
    }

    func navigate(tab: BrowserTab? = nil, to url: URL) {
        guard let target = tab ?? currentTab else { return }
        if let scheme = url.scheme?.lowercased(), !["http", "https", "file", "masar-ext", "about"].contains(scheme) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return
        }
        target.lastError = nil
        target.hasPage = true
        target.url = url
        target.webView.load(URLRequest(url: url))
    }

    func navigateCurrent(_ text: String) {
        guard let url = Self.resolveInput(text) else { return }
        navigate(to: url)
        isEditingAddress = false
        addressText = ""
    }

    func beginEditingAddress() {
        addressText = currentTab?.url?.absoluteString ?? ""
        isEditingAddress = true
    }

    func cancelEditingAddress() {
        isEditingAddress = false
        addressText = ""
    }

    static func resolveInput(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("masar-ext://") || lower.hasPrefix("about:") || lower.hasPrefix("file:") {
            return URL(string: text)
        }
        if !text.contains(" ") {
            if let comps = URLComponents(string: text), let scheme = comps.scheme?.lowercased(), !scheme.isEmpty {
                let isHostPort = lower.hasPrefix("localhost:") || scheme.contains(".")
                if !isHostPort && text.contains("://") == false {
                    // Handles mailto:, tel:, etc.
                    if let url = URL(string: text) { return url }
                }
                if isHostPort {
                    return URL(string: "https://" + text)
                }
            }
        }
        let looksLikeHost = !text.contains(" ") && (text.contains(".") || lower.hasPrefix("localhost"))
        if looksLikeHost {
            return URL(string: "https://" + text)
        }
        var comps = URLComponents(string: "https://www.google.com/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: text)]
        return comps?.url
    }

    func goBack() {
        guard let tab = currentTab, tab.webView.canGoBack else { return }
        tab.lastError = nil
        tab.webView.goBack()
    }

    func goForward() {
        guard let tab = currentTab, tab.webView.canGoForward else { return }
        tab.lastError = nil
        tab.webView.goForward()
    }

    func reloadOrStop() {
        guard let tab = currentTab else { return }
        if tab.isLoading {
            tab.webView.stopLoading()
        } else if tab.hasPage, let url = tab.url {
            tab.lastError = nil
            tab.webView.load(URLRequest(url: url))
        } else {
            tab.webView.reload()
        }
    }

    func retryCurrentPage() {
        guard let tab = currentTab else { return }
        tab.lastError = nil
        if let url = tab.url {
            tab.hasPage = true
            tab.webView.load(URLRequest(url: url))
        }
    }

    // MARK: - Extension content script injection

    private func extensionWorld(_ extId: String) -> WKContentWorld {
        if let existing = extensionWorlds[extId] { return existing }
        let world = WKContentWorld.world(name: "masar-ext-\(extId)")
        extensionWorlds[extId] = world
        return world
    }

    private func installContentScripts(for url: URL, tab: BrowserTab) {
        let controller = tab.webView.configuration.userContentController
        controller.removeAllUserScripts()

        guard let scheme = url.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) else {
            tab.activeExtensionIds = []
            return
        }

        let plan = ExtensionScriptBuilder.plan(for: url, manager: manager) { [weak self] extId in
            self?.extensionWorld(extId) ?? WKContentWorld.world(name: "masar-ext-\(extId)")
        }
        for extId in plan.extensionIds where !tab.registeredWorlds.contains(extId) {
            let world = extensionWorld(extId)
            controller.addScriptMessageHandler(self, contentWorld: world, name: "masarExt")
            tab.registeredWorlds.insert(extId)
        }
        for script in plan.scripts {
            controller.addUserScript(script)
        }
        tab.activeExtensionIds = plan.extensionIds
    }

    // MARK: - Extension management (called from UI)

    func refreshExtensions(reloadPage: Bool = true) {
        extensionRevision += 1
        reloadBackgroundExtensions()
        if reloadPage, let tab = currentTab, tab.hasPage, let url = tab.url {
            tab.lastError = nil
            tab.webView.load(URLRequest(url: url))
        }
    }

    func setExtensionEnabled(_ ext: InstalledExtension, enabled: Bool) {
        manager.setEnabled(enabled, for: ext.id)
        refreshExtensions()
    }

    func deleteExtension(_ ext: InstalledExtension) {
        if popupSession?.extensionId == ext.id {
            popupSession = nil
        }
        managersCleanup(extId: ext.id)
        manager.delete(id: ext.id)
        refreshExtensions()
        showToast("تم حذف \(ext.manifest.name)")
    }

    private func managersCleanup(extId: String) {
        actionBadges.removeValue(forKey: extId)
        actionTitles.removeValue(forKey: extId)
        backgroundRunners.removeValue(forKey: extId)
        extensionWorlds.removeValue(forKey: extId)
    }

    func importExtension(from url: URL) {
        do {
            let ext = try manager.importExtension(from: url)
            refreshExtensions()
            showToast("تمت إضافة \(ext.manifest.name) \(ext.manifest.version)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func restoreBundledValeria() {
        if let ext = manager.installBundledValeria(force: true) {
            refreshExtensions()
            showToast("تم تثبيت \(ext.manifest.name) التجريبية")
        } else {
            showToast("الإضافة التجريبية غير متوفرة.")
        }
    }

    func matchedExtensionIds(for url: URL?) -> Set<String> {
        guard let url = url else { return [] }
        var result: Set<String> = []
        for ext in manager.enabledExtensions() {
            for spec in ext.manifest.contentScripts {
                let patterns = spec.matches.compactMap { MatchPattern($0) }
                guard MatchPattern.matchesAny(url, patterns: patterns) else { continue }
                let excludes = spec.excludeMatches.compactMap { MatchPattern($0) }
                if MatchPattern.matchesAny(url, patterns: excludes) { continue }
                result.insert(ext.id)
                break
            }
        }
        return result
    }

    // MARK: - Extension menu & popup

    private enum PendingAfterDismiss {
        case openExtension(InstalledExtension)
        case openManager
    }

    private var pendingAfterDismiss: PendingAfterDismiss?

    func extensionMenuTapped() {
        showExtensionMenu = true
    }

    func activateExtensionFromMenu(_ ext: InstalledExtension) {
        pendingAfterDismiss = .openExtension(ext)
        showExtensionMenu = false
    }

    func openExtensionFromManager(_ ext: InstalledExtension) {
        pendingAfterDismiss = .openExtension(ext)
        showExtensionsManager = false
    }

    func openManagerFromMenu() {
        pendingAfterDismiss = .openManager
        showExtensionMenu = false
    }

    func extensionMenuDismissed() {
        guard let pending = pendingAfterDismiss else { return }
        pendingAfterDismiss = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            switch pending {
            case .openExtension(let ext):
                self?.openExtension(ext)
            case .openManager:
                self?.showExtensionsManager = true
            }
        }
    }

    func extensionsManagerDismissed() {
        guard case .openExtension(let ext)? = pendingAfterDismiss else { return }
        pendingAfterDismiss = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.openExtension(ext)
        }
    }

    func openExtension(_ ext: InstalledExtension) {
        guard let current = manager.installedExtension(withId: ext.id), current.enabled else {
            showToast("الإضافة متعطلة.")
            return
        }
        if let popupPath = current.popupPath {
            presentPopup(for: current, path: popupPath)
        } else if current.manifest.hasBackground, let runner = backgroundRunners[current.id] {
            let info = currentTab.map { tabInfo($0) } ?? [:]
            dispatchRawEvent(to: runner.webView, world: .page, payload: ["type": "actionClicked", "tab": info])
        } else if let options = current.manifest.optionsPath {
            presentPopup(for: current, path: options)
        } else {
            showToast("الإضافة دي مفيهاش نافذة منبثقة.")
        }
    }

    private func presentPopup(for ext: InstalledExtension, path: String) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let scheme = ExtensionSchemeHandler()
        scheme.manager = manager
        config.setURLSchemeHandler(scheme, forURLScheme: ExtensionSchemeHandler.scheme)
        let ucc = WKUserContentController()
        ucc.addScriptMessageHandler(self, contentWorld: .page, name: "masarExt")
        let shim = ExtensionScriptBuilder.shimSource(manager: manager, ext: ext, context: "popup")
        ucc.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        config.userContentController = ucc

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 420), configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.bounces = true

        let session = PopupSession(extensionId: ext.id, title: ext.popupTitle, webView: web)
        popupSession = session

        let encodedPath = path.split(separator: "/").map { part -> String in
            String(part).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(part)
        }.joined(separator: "/")
        if let url = URL(string: "\(ExtensionSchemeHandler.scheme)://\(ext.id)/\(encodedPath)") {
            web.load(URLRequest(url: url))
        }
    }

    func closePopup(_ session: PopupSession) {
        if popupSession?.id == session.id {
            popupSession = nil
        }
    }

    // MARK: - Background extensions

    func reloadBackgroundExtensions() {
        backgroundRunners.removeAll()
        for ext in manager.enabledExtensions() where ext.manifest.hasBackground {
            if let runner = makeBackgroundRunner(for: ext) {
                backgroundRunners[ext.id] = runner
            }
        }
    }

    private func makeBackgroundRunner(for ext: InstalledExtension) -> BackgroundRunner? {
        guard let descriptor = ExtensionScriptBuilder.backgroundDescriptor(for: ext, manager: manager) else { return nil }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let scheme = ExtensionSchemeHandler()
        scheme.manager = manager
        if let virtual = descriptor.virtualFile {
            scheme.virtualFiles[descriptor.path] = virtual
        }
        config.setURLSchemeHandler(scheme, forURLScheme: ExtensionSchemeHandler.scheme)
        let ucc = WKUserContentController()
        ucc.addScriptMessageHandler(self, contentWorld: .page, name: "masarExt")
        let shim = ExtensionScriptBuilder.shimSource(manager: manager, ext: ext, context: "background")
        ucc.addUserScript(WKUserScript(source: shim, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        config.userContentController = ucc

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), configuration: config)
        guard let url = URL(string: "\(ExtensionSchemeHandler.scheme)://\(ext.id)/\(descriptor.path)") else { return nil }
        web.load(URLRequest(url: url))
        return BackgroundRunner(webView: web)
    }

    // MARK: - Toasts & alerts

    func showToast(_ text: String) {
        toastMessage = text
        toastWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.toastMessage = nil
        }
        toastWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: item)
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first { $0.isKeyWindow } ?? windows.first
        var vc = window?.rootViewController
        while let presented = vc?.presentedViewController {
            vc = presented
        }
        return vc
    }

    private func presentJSAlert(title: String, message: String, completion: @escaping () -> Void) {
        guard let top = topViewController() else { completion(); return }
        let alert = UIAlertController(title: title.isEmpty ? nil : title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "حسنًا", style: .default) { _ in completion() })
        top.present(alert, animated: true)
    }

    private func presentJSConfirm(title: String, message: String, completion: @escaping (Bool) -> Void) {
        guard let top = topViewController() else { completion(false); return }
        let alert = UIAlertController(title: title.isEmpty ? nil : title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in completion(false) })
        alert.addAction(UIAlertAction(title: "موافق", style: .default) { _ in completion(true) })
        top.present(alert, animated: true)
    }

    private func presentJSPrompt(title: String, message: String, defaultText: String?, completion: @escaping (String?) -> Void) {
        guard let top = topViewController() else { completion(nil); return }
        let alert = UIAlertController(title: title.isEmpty ? nil : title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = defaultText
        }
        alert.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in completion(nil) })
        alert.addAction(UIAlertAction(title: "موافق", style: .default) { [weak alert] _ in
            completion(alert?.textFields?.first?.text)
        })
        top.present(alert, animated: true)
    }
}

// MARK: - WKNavigationDelegate

extension BrowserController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let tab = tab(for: webView) else {
            decisionHandler(.allow)
            return
        }
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        guard let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow)
            return
        }

        if ["about", "data", "javascript", "blob"].contains(scheme) {
            decisionHandler(.allow)
            return
        }

        if ["http", "https", "file"].contains(scheme) {
            if navigationAction.targetFrame == nil {
                _ = newTab(url: url, select: true)
                decisionHandler(.cancel)
                return
            }
            if navigationAction.targetFrame?.isMainFrame == true {
                tab.lastError = nil
                installContentScripts(for: url, tab: tab)
            }
            decisionHandler(.allow)
            return
        }

        if scheme == ExtensionSchemeHandler.scheme {
            decisionHandler(.allow)
            return
        }

        if navigationAction.navigationType == .linkActivated && navigationAction.targetFrame?.isMainFrame != false {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        tab.isLoading = true
        tab.lastError = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        if let url = webView.url, url.absoluteString != "about:blank" {
            tab.hasPage = true
            tab.url = url
        } else if tab.url != nil {
            tab.hasPage = true
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        tab.isLoading = false
        tab.progress = 1
        if let url = webView.url, url.absoluteString != "about:blank" {
            tab.url = url
            tab.hasPage = true
        }
        if let title = webView.title, !title.isEmpty {
            tab.title = title
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(webView, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationFailure(webView, error: error)
    }

    private func handleNavigationFailure(_ webView: WKWebView, error: Error) {
        guard let tab = tab(for: webView) else { return }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 101) { return }
        tab.isLoading = false
        tab.lastError = error.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if tab(for: webView) != nil {
            webView.reload()
        }
    }
}

// MARK: - WKUIDelegate

extension BrowserController: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            _ = newTab(url: url, select: true)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        presentJSAlert(title: webView.url?.host ?? "", message: message, completion: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        presentJSConfirm(title: webView.url?.host ?? "", message: message, completion: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        presentJSPrompt(title: webView.url?.host ?? "", message: prompt, defaultText: defaultText, completion: completionHandler)
    }
}

// MARK: - Extension bridge (JS <-> native)

extension BrowserController: WKScriptMessageHandlerWithReply {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any],
              let extId = body["extId"] as? String,
              let method = body["method"] as? String else {
            replyHandler(["error": ["message": "Bad bridge request"]], nil)
            return
        }
        let context = body["context"] as? String ?? "content"
        let params = body["params"] as? [String: Any] ?? [:]
        let webView = message.webView
        let reply: (Any?) -> Void = { result in
            replyHandler(["result": result ?? NSNull()], nil)
        }
        let fail: (String) -> Void = { text in
            replyHandler(["error": ["message": text]], nil)
        }
        handleBridge(method: method, extId: extId, context: context, params: params, webView: webView, reply: reply, fail: fail)
    }

    private func normalizedArea(_ area: String?) -> String {
        switch area ?? "local" {
        case "sync": return "sync"
        case "session": return "session"
        default: return "local"
        }
    }

    private func intParam(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    private func boolParam(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private func tabInfo(_ tab: BrowserTab) -> [String: Any] {
        let index = tabs.firstIndex(where: { $0.id == tab.id }) ?? 0
        var info: [String: Any] = [
            "id": tab.id,
            "index": index,
            "windowId": 1,
            "active": tab.id == selectedTabID,
            "highlighted": tab.id == selectedTabID,
            "selected": tab.id == selectedTabID,
            "incognito": false,
            "status": tab.isLoading ? "loading" : "complete",
            "title": tab.title.isEmpty ? (tab.url?.host ?? "") : tab.title,
        ]
        if let url = tab.url {
            info["url"] = url.absoluteString
        }
        return info
    }

    private func queryTabs(_ query: [String: Any]) -> [[String: Any]] {
        var result = tabs
        if let active = boolParam(query["active"]) {
            result = result.filter { ($0.id == selectedTabID) == active }
        }
        if let windowId = intParam(query["windowId"]), windowId != 1 {
            result = []
        }
        return result.map { tabInfo($0) }
    }

    private func senderInfo(context: String, extId: String, webView: WKWebView?) -> [String: Any] {
        var sender: [String: Any] = ["id": extId]
        if context == "content", let webView = webView, let tab = tab(for: webView) {
            sender["tab"] = tabInfo(tab)
            if let url = tab.url { sender["url"] = url.absoluteString }
        } else if let ext = manager.installedExtension(withId: extId) {
            if context == "popup", let path = ext.popupPath {
                sender["url"] = "\(ExtensionSchemeHandler.scheme)://\(extId)/\(path)"
            } else if context == "background" {
                sender["url"] = "\(ExtensionSchemeHandler.scheme)://\(extId)/__background__"
            }
        }
        return sender
    }

    private func resolveExtensionOrWebURL(_ raw: String, extId: String, context: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("about:") || lower.hasPrefix("file:") {
            return URL(string: trimmed)
        }
        if lower.hasPrefix("\(ExtensionSchemeHandler.scheme)://") {
            return URL(string: trimmed)
        }
        if !trimmed.contains(" ") {
            // Extension-relative paths (popup/options pages) or hostnames.
            if trimmed.contains(".") && !trimmed.hasPrefix("/") && !trimmed.hasSuffix(".html") {
                return URL(string: "https://" + trimmed)
            }
            if context != "content" || trimmed.hasSuffix(".html") || trimmed.hasPrefix("/") {
                var path = trimmed
                while path.hasPrefix("/") { path.removeFirst() }
                return URL(string: "\(ExtensionSchemeHandler.scheme)://\(extId)/\(path)")
            }
        }
        return Self.resolveInput(trimmed)
    }

    private func handleBridge(method: String, extId: String, context: String, params: [String: Any], webView: WKWebView?, reply: @escaping (Any?) -> Void, fail: @escaping (String) -> Void) {
        switch method {
        case "log":
            print("[MasarExt \(extId)] \(params["message"] ?? "")")
            reply(["ok": true])

        case "storage.get":
            let keys = params["keys"] as? [String]
            let data = manager.storageSnapshot(extId: extId, area: params["area"] as? String, keys: keys)
            reply(["data": data])

        case "storage.set":
            let items = params["items"] as? [String: Any] ?? [:]
            let area = params["area"] as? String ?? "local"
            let changes = manager.storageSet(extId: extId, area: area, items: items)
            reply(["ok": true])
            if !changes.isEmpty {
                broadcastStorageChanged(extId: extId, area: normalizedArea(area), changes: changes)
            }

        case "storage.remove":
            let keys = params["keys"] as? [String] ?? []
            let area = params["area"] as? String ?? "local"
            let changes = manager.storageRemove(extId: extId, area: area, keys: keys)
            reply(["ok": true])
            if !changes.isEmpty {
                broadcastStorageChanged(extId: extId, area: normalizedArea(area), changes: changes)
            }

        case "storage.clear":
            let area = params["area"] as? String ?? "local"
            let changes = manager.storageClear(extId: extId, area: area)
            reply(["ok": true])
            if !changes.isEmpty {
                broadcastStorageChanged(extId: extId, area: normalizedArea(area), changes: changes)
            }

        case "tabs.query":
            let query = params["query"] as? [String: Any] ?? [:]
            reply(["tabs": queryTabs(query)])

        case "tabs.get":
            guard let tabId = intParam(params["tabId"]), let tab = tabs.first(where: { $0.id == tabId }) else {
                fail("No tab with id")
                return
            }
            reply(["tab": tabInfo(tab)])

        case "tabs.sendMessage":
            guard let tabId = intParam(params["tabId"]), let tab = tabs.first(where: { $0.id == tabId }) else {
                fail("No tab with id")
                return
            }
            guard manager.enabledExtension(withId: extId) != nil, tab.activeExtensionIds.contains(extId) else {
                fail("Could not establish connection. Receiving end does not exist.")
                return
            }
            let payload = params["message"] ?? NSNull()
            let sender = senderInfo(context: context, extId: extId, webView: webView)
            dispatchRuntimeMessage(
                webView: tab.webView,
                world: extensionWorld(extId),
                extId: extId,
                message: payload,
                sender: sender
            ) { result in
                switch result {
                case .success(let response):
                    reply(["response": response ?? NSNull()])
                case .failure(let error):
                    fail(error.message)
                }
            }

        case "runtime.sendMessage":
            let payload = params["message"] ?? NSNull()
            let sender = senderInfo(context: context, extId: extId, webView: webView)
            if let runner = backgroundRunners[extId] {
                dispatchRuntimeMessage(
                    webView: runner.webView,
                    world: .page,
                    extId: extId,
                    message: payload,
                    sender: sender
                ) { result in
                    switch result {
                    case .success(let response):
                        reply(["response": response ?? NSNull()])
                    case .failure(let error):
                        fail(error.message)
                    }
                }
                return
            }
            if let session = popupSession, session.extensionId == extId, context != "popup" {
                dispatchRuntimeMessage(
                    webView: session.webView,
                    world: .page,
                    extId: extId,
                    message: payload,
                    sender: sender
                ) { result in
                    switch result {
                    case .success(let response):
                        reply(["response": response ?? NSNull()])
                    case .failure(let error):
                        fail(error.message)
                    }
                }
                return
            }
            fail("Could not establish connection. Receiving end does not exist.")

        case "messageResponse":
            if let requestId = params["requestId"] as? String {
                resolvePending(
                    requestId: requestId,
                    response: params["response"],
                    handled: boolParam(params["handled"]) ?? true
                )
            }
            reply(["ok": true])

        case "tabs.create":
            let props = params["props"] as? [String: Any] ?? [:]
            var target: URL?
            if let raw = props["url"] as? String, !raw.isEmpty {
                target = resolveExtensionOrWebURL(raw, extId: extId, context: context)
            }
            let created = newTab(url: target, select: true)
            reply(["tab": tabInfo(created)])

        case "tabs.update":
            let rawTabId = intParam(params["tabId"]) ?? currentTab?.id
            guard let tabId = rawTabId, let tab = tabs.first(where: { $0.id == tabId }) else {
                fail("No tab with id")
                return
            }
            let props = params["props"] as? [String: Any] ?? [:]
            if let raw = props["url"] as? String, !raw.isEmpty, let url = resolveExtensionOrWebURL(raw, extId: extId, context: context) {
                navigate(tab: tab, to: url)
            }
            if boolParam(props["active"]) == true {
                selectedTabID = tab.id
            }
            reply(["tab": tabInfo(tab)])

        case "scripting.executeScript":
            let injection = params["injection"] as? [String: Any] ?? params
            let target = injection["target"] as? [String: Any] ?? [:]
            let rawTabId = intParam(target["tabId"]) ?? currentTab?.id
            guard let tabId = rawTabId, let tab = tabs.first(where: { $0.id == tabId }) else {
                fail("No tab with id")
                return
            }
            guard manager.enabledExtension(withId: extId) != nil else {
                fail("Extension is not enabled")
                return
            }
            var source: String?
            if let files = injection["files"] as? [String], !files.isEmpty, let ext = manager.installedExtension(withId: extId) {
                let code = files.compactMap { manager.readTextFile(for: ext, relativePath: $0) }.joined(separator: "\n;\n")
                if !code.isEmpty { source = code }
            } else if let funcCode = injection["func"] as? String {
                let args = injection["args"] as? [Any] ?? []
                let argsJSON = masarJSONString(args) ?? "[]"
                source = "(\(funcCode)).apply(null, \(argsJSON))"
            }
            guard let js = source, !js.isEmpty else {
                fail("Nothing to execute")
                return
            }
            let world = extensionWorld(extId)
            tab.webView.evaluateJavaScript(js, in: nil, in: world) { result in
                switch result {
                case .success(let value):
                    reply(["results": [["result": value]]])
                case .failure(let error):
                    fail(error.localizedDescription)
                }
            }

        case "clipboard.write":
            UIPasteboard.general.string = params["text"] as? String ?? ""
            reply(["ok": true])

        case "clipboard.read":
            reply(["text": UIPasteboard.general.string ?? ""])

        case "action.setBadgeText":
            let text = params["text"] as? String ?? ""
            if text.isEmpty {
                actionBadges.removeValue(forKey: extId)
            } else {
                actionBadges[extId] = text
            }
            extensionRevision += 1
            reply(["ok": true])

        case "action.setTitle":
            if let title = params["title"] as? String {
                actionTitles[extId] = title
            }
            extensionRevision += 1
            reply(["ok": true])

        case "action.getTitle":
            let title = actionTitles[extId] ?? manager.installedExtension(withId: extId)?.popupTitle ?? ""
            reply(["title": title])

        case "action.setBadgeBackgroundColor", "action.setIcon":
            reply(["ok": true])

        case "popup.size":
            if let session = popupSession, let webView = webView, session.webView === webView {
                let raw = (params["height"] as? NSNumber).map { CGFloat(truncating: $0) } ?? session.contentHeight
                let clamped = max(140, min(720, raw))
                if abs(session.contentHeight - clamped) > 1 {
                    session.contentHeight = clamped
                }
            }
            reply(["ok": true])

        case "download":
            let filename = params["filename"] as? String ?? "download.bin"
            let base64 = params["base64"] as? String ?? ""
            if let url = manager.saveDownload(filename: filename, base64: base64) {
                reply(["ok": true, "path": url.path])
                showToast("تم حفظ \(url.lastPathComponent) في الملفات ← مسار ← Downloads")
            } else {
                fail("تعذّر حفظ الملف")
            }

        default:
            fail("Masar: unsupported API \(method)")
        }
    }

    private func dispatchRawEvent(to webView: WKWebView, world: WKContentWorld, payload: [String: Any]) {
        guard let json = masarJSONString(payload) else { return }
        let js = "window.__masarExtDispatch && window.__masarExtDispatch(\(json));"
        webView.evaluateJavaScript(js, in: nil, in: world, completionHandler: nil)
    }

    private func broadcastStorageChanged(extId: String, area: String, changes: [String: Any]) {
        let payload: [String: Any] = [
            "type": "storageChanged",
            "changes": changes,
            "area": area,
        ]
        let world = extensionWorld(extId)
        for tab in tabs where tab.activeExtensionIds.contains(extId) {
            dispatchRawEvent(to: tab.webView, world: world, payload: payload)
        }
        if let session = popupSession, session.extensionId == extId {
            dispatchRawEvent(to: session.webView, world: .page, payload: payload)
        }
        if let runner = backgroundRunners[extId] {
            dispatchRawEvent(to: runner.webView, world: .page, payload: payload)
        }
    }

    private func dispatchRuntimeMessage(webView: WKWebView, world: WKContentWorld, extId: String, message: Any, sender: [String: Any], completion: @escaping (Result<Any?, BridgeFailure>) -> Void) {
        let requestId = UUID().uuidString
        let payload: [String: Any] = [
            "type": "runtimeMessage",
            "message": message,
            "sender": sender,
            "requestId": requestId,
        ]
        guard let json = masarJSONString(payload) else {
            completion(.failure(BridgeFailure("Message encoding failed.")))
            return
        }
        let js = "window.__masarExtDispatch && window.__masarExtDispatch(\(json));"
        let timeout = DispatchWorkItem { [weak self] in
            self?.resolvePending(requestId: requestId, response: nil, handled: false, timedOut: true)
        }
        pendingMessages[requestId] = PendingMessage(completion: completion, timeout: timeout, webView: webView)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
        webView.evaluateJavaScript(js, in: nil, in: world) { [weak self] result in
            if case .failure(let error) = result {
                self?.resolvePending(
                    requestId: requestId,
                    response: nil,
                    handled: false,
                    failureMessage: "Could not establish connection. \(error.localizedDescription)"
                )
            }
        }
    }

    private func resolvePending(requestId: String, response: Any?, handled: Bool, timedOut: Bool = false, failureMessage: String? = nil) {
        guard let pending = pendingMessages.removeValue(forKey: requestId) else { return }
        pending.timeout.cancel()
        if let failureMessage = failureMessage {
            pending.completion(.failure(BridgeFailure(failureMessage)))
            return
        }
        if timedOut {
            pending.completion(.failure(BridgeFailure("The message port closed before a response was received.")))
            return
        }
        if !handled {
            pending.completion(.failure(BridgeFailure("Could not establish connection. Receiving end does not exist.")))
            return
        }
        pending.completion(.success(response))
    }

    private func resolvePendingMessages(forWebView webView: WKWebView, message: String) {
        let matching = pendingMessages.filter { $0.value.webView === webView }
        for (requestId, pending) in matching {
            pendingMessages.removeValue(forKey: requestId)
            pending.timeout.cancel()
            pending.completion(.failure(BridgeFailure(message)))
        }
    }
}
