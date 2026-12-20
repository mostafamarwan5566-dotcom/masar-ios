import Combine
import SwiftUI
import UIKit
import WebKit

struct ExtensionRuntime {
    let id: String
    let webExtension: WKWebExtension
    let context: WKWebExtensionContext
}

@MainActor
final class BrowserController: NSObject, ObservableObject {
    let manager = ExtensionManager.shared
    let wkController = WKWebExtensionController()
    private(set) var extensionWindow: BrowserWindow?

    @Published var tabs: [BrowserTab] = []
    @Published var selectedTabID: Int = 0
    @Published var isEditingAddress = false
    @Published var addressText = ""
    @Published var showTabSwitcher = false
    @Published var showExtensionsManager = false
    @Published var showExtensionMenu = false
    @Published var toastMessage: String?
    @Published var extensionRevision = 0
    @Published var loadingExtensionIds: Set<String> = []
    @Published var extensionLoadErrors: [String: String] = [:]
    @Published var extensionIcons: [String: UIImage] = [:]
    @Published var downloadsRevision = 0
    @Published var nightModeEnabled: Bool = UserDefaults.standard.bool(forKey: "masar.nightMode.enabled")
    @Published var adBlockEnabled: Bool = AdBlocker.shared.isEnabled
    @Published var showDownloads = false
    @Published var showHistory = false
    @Published var isSavingPDF = false

    let downloadManager = DownloadManager()
    let history = HistoryStore.shared
    private(set) var runtimes: [String: ExtensionRuntime] = [:]
    private weak var presentedExtensionPopup: UIViewController?
    private var extensionActionGeneration = 0
    private var nextTabID = 1
    private var tabCancellables: [Int: AnyCancellable] = [:]
    private var controllerCancellables = Set<AnyCancellable>()
    private var toastWorkItem: DispatchWorkItem?
    private var pendingAfterDismiss: PendingAfterDismiss?

    static let nightModeStyleID = "__masar_night_mode__"
    private static let nightModeUserScriptSource = """
    (function(){
      var id='__masar_night_mode__';
      if (document.getElementById(id)) return;
      var style=document.createElement('style');
      style.id=id;
      style.textContent='html{filter:invert(1) hue-rotate(180deg) !important;background-color:#0d0d0d !important}img,video,picture,canvas,iframe,svg,image{filter:invert(1) hue-rotate(180deg) !important}';
      (document.head||document.documentElement).appendChild(style);
    })();
    """
    private static let nightModeRemoveSource = """
    (function(){
      var old=document.getElementById('__masar_night_mode__');
      if (old) old.remove();
    })();
    """

    override init() {
        super.init()
        manager.reloadFromDisk()
        manager.installBundledValeriaIfNeeded()
        manager.reloadFromDisk()
        wkController.delegate = self
        extensionWindow = BrowserWindow(controller: self)
        downloadManager.resumeWebViewProvider = { [weak self] in
            self?.currentTab?.webView ?? self?.tabs.first?.webView
        }
        downloadManager.onEvent = { [weak self] message in
            self?.showToast(message)
            self?.downloadsRevision += 1
        }
        downloadManager.$completedRevision
            .sink { [weak self] _ in self?.downloadsRevision += 1 }
            .store(in: &controllerCancellables)
        _ = newTab(select: true)
        loadAllExtensions()
        AdBlocker.shared.prepare { [weak self] _ in
            Task { @MainActor in
                self?.refreshAdBlockRules(reload: false)
            }
        }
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
    func newTab(url: URL? = nil, select: Bool = true, configuration: WKWebViewConfiguration? = nil) -> BrowserTab {
        let previousSelected = currentTab
        let config = configuration ?? makeConfiguration()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = true
        web.scrollView.keyboardDismissMode = .onDrag
        let tab = BrowserTab(id: nextTabID, webView: web)
        nextTabID += 1
        tab.controller = self
        tabs.append(tab)
        tabCancellables[tab.id] = tab.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        wkController.didOpenTab(tab)
        if select {
            selectedTabID = tab.id
            if let previous = previousSelected, previous.id != tab.id {
                wkController.didDeselectTabs([previous])
            }
            wkController.didSelectTabs([tab])
            wkController.didActivateTab(tab, previousActiveTab: previousSelected)
        }
        if let url = url {
            navigate(tab: tab, to: url)
        }
        return tab
    }

    func closeTab(_ tab: BrowserTab) {
        wkController.didCloseTab(tab, windowIsClosing: false)
        let wasSelected = tab.id == selectedTabID
        let index = tabs.firstIndex(where: { $0.id == tab.id }) ?? 0
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tabs.removeAll { $0.id == tab.id }
        tabCancellables[tab.id] = nil
        if tabs.isEmpty {
            _ = newTab(select: true)
        } else if wasSelected {
            let newIndex = min(index, tabs.count - 1)
            let next = tabs[newIndex]
            selectedTabID = next.id
            wkController.didSelectTabs([next])
            wkController.didActivateTab(next, previousActiveTab: nil)
        }
    }

    func selectTab(_ tab: BrowserTab) {
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        let previous = currentTab
        selectedTabID = tab.id
        showTabSwitcher = false
        if let previous = previous, previous.id != tab.id {
            wkController.didDeselectTabs([previous])
            wkController.didSelectTabs([tab])
            wkController.didActivateTab(tab, previousActiveTab: previous)
        }
    }

    func closeAllTabs() {
        let existing = tabs
        tabs = []
        for tab in existing {
            wkController.didCloseTab(tab, windowIsClosing: false)
            tab.webView.stopLoading()
            tab.webView.navigationDelegate = nil
            tab.webView.uiDelegate = nil
        }
        tabCancellables.removeAll()
        _ = newTab(select: true)
    }

    // MARK: - Navigation

    /// Returns the extension-page web view configuration (required to load
    /// `webkit-extension://` pages) for the owning extension of `url`.
    private func extensionConfiguration(for url: URL?) -> WKWebViewConfiguration? {
        guard let url = url, url.scheme?.lowercased() == "webkit-extension" else { return nil }
        let host = url.host
        for runtime in runtimes.values where runtime.context.baseURL.host == host {
            return runtime.context.webViewConfiguration
        }
        return nil
    }

    func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        config.webExtensionController = wkController
        let contentController = WKUserContentController()
        if adBlockEnabled, let list = AdBlocker.shared.ruleList {
            contentController.add(list)
        }
        if nightModeEnabled {
            contentController.addUserScript(WKUserScript(source: Self.nightModeUserScriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        config.userContentController = contentController
        return config
    }

    // MARK: - Night mode & ad blocker

    func setNightMode(_ enabled: Bool) {
        nightModeEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "masar.nightMode.enabled")
        for tab in tabs {
            let controller = tab.webView.configuration.userContentController
            controller.removeAllUserScripts()
            if enabled {
                controller.addUserScript(WKUserScript(source: Self.nightModeUserScriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            }
            applyNightMode(to: tab, enabled: enabled)
        }
        showToast(enabled ? "تم تشغيل الوضع الليلي" : "تم إيقاف الوضع الليلي")
    }

    private func applyNightMode(to tab: BrowserTab, enabled: Bool) {
        let url = tab.webView.url?.absoluteString ?? ""
        guard url.hasPrefix("http://") || url.hasPrefix("https://") else { return }
        tab.webView.evaluateJavaScript(enabled ? Self.nightModeUserScriptSource : Self.nightModeRemoveSource, completionHandler: nil)
    }

    func setAdBlockEnabled(_ enabled: Bool) {
        adBlockEnabled = enabled
        AdBlocker.shared.isEnabled = enabled
        AdBlocker.shared.prepare { [weak self] _ in
            Task { @MainActor in
                self?.refreshAdBlockRules(reload: true)
                self?.showToast(enabled ? "تم تشغيل مانع الإعلانات" : "تم إيقاف مانع الإعلانات")
            }
        }
    }

    private func refreshAdBlockRules(reload: Bool) {
        let list = adBlockEnabled ? AdBlocker.shared.ruleList : nil
        for tab in tabs {
            let controller = tab.webView.configuration.userContentController
            controller.removeAllContentRuleLists()
            if let list = list {
                controller.add(list)
            }
        }
        if reload {
            reloadCurrentTabIfNeeded()
        }
    }

    // MARK: - Save page as PDF

    func savePageAsPDF() {
        guard let tab = currentTab, tab.hasPage else {
            showToast("مفيش صفحة مفتوحة لحفظها.")
            return
        }
        guard !isSavingPDF else { return }
        isSavingPDF = true
        showToast("جاري حفظ الصفحة PDF…")
        let webView = tab.webView
        let config = WKPDFConfiguration()
        webView.createPDF(configuration: config) { [weak self] result in
            Task { @MainActor in
                guard let self = self else { return }
                self.isSavingPDF = false
                switch result {
                case .success(let data):
                    let dir = self.downloadsDirectory()
                    let rawTitle = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = rawTitle.isEmpty ? (tab.url?.host ?? "صفحة") : rawTitle
                    var name = Self.sanitizedFilename(base)
                    if !name.lowercased().hasSuffix(".pdf") {
                        name += ".pdf"
                    }
                    let destination = Self.uniqueURL(in: dir, name: name)
                    do {
                        try data.write(to: destination, options: .atomic)
                        self.downloadsRevision += 1
                        self.showToast("تم حفظ الصفحة في التنزيلات: \(destination.lastPathComponent)")
                    } catch {
                        self.showToast("تعذّر حفظ PDF: \(error.localizedDescription)")
                    }
                case .failure(let error):
                    self.showToast("تعذّر حفظ PDF: \(error.localizedDescription)")
                }
            }
        }
    }

    func navigate(tab: BrowserTab? = nil, to url: URL) {
        guard let target = tab ?? currentTab else { return }
        if let scheme = url.scheme?.lowercased(), !["http", "https", "file", "about", "webkit-extension"].contains(scheme) {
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
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("about:") || lower.hasPrefix("file:") {
            return URL(string: text)
        }
        if !text.contains(" ") {
            if let comps = URLComponents(string: text), let scheme = comps.scheme?.lowercased(), !scheme.isEmpty {
                let isHostPort = lower.hasPrefix("localhost:") || scheme.contains(".")
                if !isHostPort && text.contains("://") == false {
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

    func reloadCurrentTabIfNeeded() {
        guard let tab = currentTab, tab.hasPage, let url = tab.url else { return }
        tab.lastError = nil
        tab.webView.load(URLRequest(url: url))
    }

    // MARK: - Extensions: runtime lifecycle

    func loadAllExtensions() {
        for ext in manager.enabledExtensions() {
            loadExtension(ext)
        }
    }

    func loadExtension(_ ext: InstalledExtension) {
        guard runtimes[ext.id] == nil, !loadingExtensionIds.contains(ext.id) else { return }
        loadingExtensionIds.insert(ext.id)
        extensionLoadErrors.removeValue(forKey: ext.id)
        extensionRevision += 1
        let directory = ext.directory
        let id = ext.id
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let webExt = try await WKWebExtension(resourceBaseURL: directory)
                if let installed = self.manager.installedExtension(withId: id), installed.enabled, self.runtimes[id] == nil {
                    try self.activateRuntime(webExt: webExt, id: id)
                }
            } catch {
                self.extensionLoadErrors[id] = Self.describeExtensionError(error)
            }
            self.loadingExtensionIds.remove(id)
            self.extensionRevision += 1
        }
    }

    private func activateRuntime(webExt: WKWebExtension, id: String) throws {
        let context = WKWebExtensionContext(for: webExt)
        for permission in webExt.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        for pattern in webExt.allRequestedMatchPatterns {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
        try wkController.load(context)
        runtimes[id] = ExtensionRuntime(id: id, webExtension: webExt, context: context)
        if let window = extensionWindow {
            context.didOpenWindow(window)
            context.didFocusWindow(window)
            for tab in tabs {
                context.didOpenTab(tab)
            }
            if let current = currentTab {
                context.didActivateTab(current, previousActiveTab: nil)
            }
        }
        if let icon = webExt.icon(for: CGSize(width: 128, height: 128)) {
            extensionIcons[id] = icon
        }
        reloadCurrentTabIfNeeded()
    }

    func unloadExtension(id: String) {
        guard let runtime = runtimes[id] else { return }
        presentedExtensionPopup?.dismiss(animated: false)
        presentedExtensionPopup = nil
        try? wkController.unload(runtime.context)
        runtimes[id] = nil
        extensionIcons[id] = nil
        extensionLoadErrors.removeValue(forKey: id)
        extensionRevision += 1
    }

    static func describeExtensionError(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == WKWebExtension.errorDomain,
           let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return underlying.localizedDescription
        }
        return error.localizedDescription
    }

    // MARK: - Extensions: management actions (called from UI)

    func setExtensionEnabled(_ ext: InstalledExtension, enabled: Bool) {
        manager.setEnabled(enabled, for: ext.id)
        extensionRevision += 1
        if enabled {
            loadExtension(ext)
        } else {
            unloadExtension(id: ext.id)
            reloadCurrentTabIfNeeded()
        }
    }

    func deleteExtension(_ ext: InstalledExtension) {
        presentedExtensionPopup?.dismiss(animated: false)
        presentedExtensionPopup = nil
        unloadExtension(id: ext.id)
        manager.delete(id: ext.id)
        extensionRevision += 1
        reloadCurrentTabIfNeeded()
        showToast("تم حذف \(ext.manifest.name)")
    }

    func importExtension(from url: URL, completion: ((Result<InstalledExtension, Error>) -> Void)? = nil) {
        do {
            let ext = try manager.importExtension(from: url)
            extensionRevision += 1
            loadExtension(ext)
            showToast("تمت إضافة \(ext.manifest.name) \(ext.manifest.version)")
            completion?(.success(ext))
        } catch {
            showToast(error.localizedDescription)
            completion?(.failure(error))
        }
    }

    func restoreBundledValeria() {
        if let ext = manager.installBundledValeria(force: true) {
            extensionRevision += 1
            loadExtension(ext)
            showToast("تم تثبيت \(ext.manifest.name) التجريبية")
        } else {
            showToast("الإضافة التجريبية غير متوفرة.")
        }
    }

    // MARK: - Extensions: menu, action & popup

    private enum PendingAfterDismiss {
        case openExtension(InstalledExtension)
        case openManager
    }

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
        guard let tab = currentTab else {
            showToast("مفيش تبويب مفتوح.")
            return
        }
        guard let runtime = runtimes[ext.id] else {
            if loadingExtensionIds.contains(ext.id) {
                showToast("الإضافة لسه بتتجهز… جرّب تاني بعد لحظة.")
            } else if let error = extensionLoadErrors[ext.id] {
                showToast("الإضافة مش اتحمّلت: \(error)")
            } else {
                showToast("الإضافة مش مفعّلة.")
            }
            return
        }
        guard let action = runtime.context.action(for: tab) else {
            showToast("الإضافة دي مفيهاش نافذة منبثقة أو إجراء.")
            return
        }
        if !action.presentsPopup && !runtime.webExtension.hasBackgroundContent {
            showToast("الإضافة دي مفيهاش نافذة منبثقة.")
            return
        }
        let generation = extensionActionGeneration
        runtime.context.performAction(for: tab)
        guard !action.presentsPopup else { return }
        // Extensions without a default_popup (e.g. Dot Bypasser) react to the
        // action click from their background script, usually by opening an
        // extension page in a new tab. If WebKit/WebExtension doesn't deliver
        // that (or the background doesn't open anything), fall back to opening
        // the extension's options page after a short grace period.
        let existingTabIDs = Set(tabs.map { $0.id })
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self, self.extensionActionGeneration == generation else { return }
            let openedExtensionTab = self.tabs.contains { candidate in
                guard !existingTabIDs.contains(candidate.id) else { return false }
                return candidate.url?.scheme?.lowercased() == "webkit-extension"
            }
            if openedExtensionTab { return }
            if let optionsURL = runtime.context.optionsPageURL {
                self.openExtensionPage(runtime: runtime, url: optionsURL)
            } else if runtime.webExtension.hasBackgroundContent {
                self.showToast("الإضافة دي مفيهاش صفحة تفتح.")
            }
        }
    }

    private func openExtensionPage(runtime: ExtensionRuntime, url: URL) {
        if let config = runtime.context.webViewConfiguration {
            _ = newTab(url: url, select: true, configuration: config)
        } else {
            presentExtensionPage(context: runtime.context, url: url, title: runtime.webExtension.displayName ?? "الإضافة")
        }
    }

    func badge(for ext: InstalledExtension) -> String? {
        guard let runtime = runtimes[ext.id], let tab = currentTab else { return nil }
        guard let badge = runtime.context.action(for: tab)?.badgeText, !badge.isEmpty else { return nil }
        return badge
    }

    var currentToolbarBadge: String? {
        guard let tab = currentTab else { return nil }
        for ext in manager.enabledExtensions() {
            guard let runtime = runtimes[ext.id] else { continue }
            if let badge = runtime.context.action(for: tab)?.badgeText, !badge.isEmpty {
                return badge
            }
        }
        return nil
    }

    func isExtensionActive(on tab: BrowserTab?, ext: InstalledExtension) -> Bool {
        guard let url = tab?.url else { return false }
        for spec in ext.manifest.contentScripts {
            let patterns = spec.matches.compactMap { MatchPattern($0) }
            guard MatchPattern.matchesAny(url, patterns: patterns) else { continue }
            let excludes = spec.excludeMatches.compactMap { MatchPattern($0) }
            if MatchPattern.matchesAny(url, patterns: excludes) { continue }
            return true
        }
        return false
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

    func presentExtensionPage(context: WKWebExtensionContext, url: URL, title: String) {
        guard let top = topViewController() else { return }
        let page = ExtensionPageViewController(context: context, url: url, title: title)
        let nav = UINavigationController(rootViewController: page)
        nav.modalPresentationStyle = .pageSheet
        top.present(nav, animated: true)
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

    func topViewController() -> UIViewController? {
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

        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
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
            }
            decisionHandler(.allow)
            return
        }

        if scheme == "webkit-extension" {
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

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().contains("attachment") {
            decisionHandler(.download)
            return
        }
        if !navigationResponse.canShowMIMEType && navigationResponse.isForMainFrame {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        downloadManager.register(download: download, sourceURL: download.originalRequest?.url ?? download.originalRequest?.url)
        markDownloadStarted(webView)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        downloadManager.register(download: download, sourceURL: download.originalRequest?.url ?? download.originalRequest?.url)
        markDownloadStarted(webView)
    }

    private func markDownloadStarted(_ webView: WKWebView) {
        guard let tab = tab(for: webView) else { return }
        tab.isLoading = false
        wkController.didChangeTabProperties([.loading], for: tab)
        if webView.url == nil || webView.url?.absoluteString == "about:blank" {
            tab.hasPage = false
            tab.url = nil
            tab.lastError = nil
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        tab.isLoading = true
        tab.lastError = nil
        wkController.didChangeTabProperties([.loading], for: tab)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let tab = tab(for: webView) else { return }
        if let url = webView.url, url.absoluteString != "about:blank" {
            tab.hasPage = true
            tab.url = url
        } else if tab.url != nil {
            tab.hasPage = true
        }
        wkController.didChangeTabProperties([.URL, .loading], for: tab)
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
        wkController.didChangeTabProperties([.URL, .title, .loading], for: tab)
        if let url = tab.url {
            HistoryStore.shared.record(url: url, title: tab.title)
        }
        if nightModeEnabled {
            applyNightMode(to: tab, enabled: true)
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
        wkController.didChangeTabProperties([.loading], for: tab)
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
            let extConfig = url.scheme?.lowercased() == "webkit-extension" ? extensionConfiguration(for: url) : nil
            _ = newTab(url: url, select: true, configuration: extConfig)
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

// MARK: - Downloads helpers

extension BrowserController {
    func downloadsDirectory() -> URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func downloadFiles() -> [URL] {
        downloadManager.completedFiles().map { $0.url }
    }

    func fileSizeText(for url: URL) -> String {
        downloadManager.fileSizeText(for: url)
    }

    // MARK: - Extension export

    func exportExtension(_ ext: InstalledExtension) -> URL? {
        do {
            let url = try manager.exportExtension(id: ext.id)
            showToast("تم تجهيز \(url.lastPathComponent) للتصدير")
            return url
        } catch {
            showToast("تعذّر تصدير الإضافة: \(error.localizedDescription)")
            return nil
        }
    }

    static func sanitizedFilename(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for bad in ["/", "\\", ":", "\0"] {
            name = name.replacingOccurrences(of: bad, with: "_")
        }
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download-\(Int(Date().timeIntervalSince1970)).bin" }
        return String(name.prefix(150))
    }

    static func uniqueURL(in dir: URL, name: String) -> URL {
        let fm = FileManager.default
        let ns = name as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var candidate = dir.appendingPathComponent(name)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = dir.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }
}

// MARK: - WKWebExtensionControllerDelegate

extension BrowserController: WKWebExtensionControllerDelegate {
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        if let window = extensionWindow { return [window] }
        return []
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        extensionWindow
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, Error?) -> Void) {
        extensionActionGeneration += 1
        let url = configuration.url
        if let url = url, url.scheme?.lowercased() == "webkit-extension" {
            let extConfig = context.webViewConfiguration ?? extensionConfiguration(for: url)
            if let extConfig = extConfig {
                let created = newTab(url: url, select: configuration.shouldBeActive, configuration: extConfig)
                completionHandler(created, nil)
            } else {
                presentExtensionPage(context: context, url: url, title: context.webExtension.displayName ?? "الإضافة")
                completionHandler(nil, nil)
            }
            return
        }
        let created = newTab(url: url, select: configuration.shouldBeActive)
        completionHandler(created, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, Error?) -> Void) {
        extensionActionGeneration += 1
        if configuration.tabURLs.isEmpty {
            _ = newTab(select: configuration.shouldBeFocused)
        } else {
            for (index, url) in configuration.tabURLs.enumerated() {
                let extConfig = (url.scheme?.lowercased() == "webkit-extension")
                    ? (context.webViewConfiguration ?? extensionConfiguration(for: url))
                    : nil
                _ = newTab(url: url, select: index == 0 && configuration.shouldBeFocused, configuration: extConfig)
            }
        }
        if let window = extensionWindow {
            completionHandler(window, nil)
        } else {
            completionHandler(nil, NSError(domain: WKWebExtension.errorDomain, code: 0, userInfo: [NSLocalizedDescriptionKey: "No window available."]))
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        extensionActionGeneration += 1
        guard let url = context.optionsPageURL else {
            completionHandler(NSError(domain: WKWebExtension.errorDomain, code: 0, userInfo: [NSLocalizedDescriptionKey: "No options page available."]))
            return
        }
        presentExtensionPage(context: context, url: url, title: context.webExtension.displayName ?? "الإعدادات")
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        completionHandler(permissions, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>, in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        completionHandler(matchPatterns, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        completionHandler(urls, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext, completionHandler: @escaping (Error?) -> Void) {
        extensionActionGeneration += 1
        guard let popup = action.popupViewController else {
            completionHandler(NSError(domain: WKWebExtension.errorDomain, code: 0, userInfo: [NSLocalizedDescriptionKey: "Extension popup is unavailable."]))
            return
        }
        presentedExtensionPopup = popup
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let top = self.topViewController() else {
                completionHandler(nil)
                return
            }
            top.present(popup, animated: true) {
                completionHandler(nil)
            }
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        extensionRevision += 1
    }
}
