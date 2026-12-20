import Foundation
import WebKit

/// Bundled ad/tracker blocking rules compiled into a `WKContentRuleList`.
final class AdBlocker {
    static let shared = AdBlocker()

    private let defaults = UserDefaults.standard
    private static let enabledKey = "masar.adblock.enabled"
    private static let identifier = "masar-adblock-v3"

    private(set) var ruleList: WKContentRuleList?
    private var isCompiling = false
    private var waiters: [(Bool) -> Void] = []

    var isEnabled: Bool {
        get {
            if defaults.object(forKey: Self.enabledKey) == nil { return true }
            return defaults.bool(forKey: Self.enabledKey)
        }
        set {
            defaults.set(newValue, forKey: Self.enabledKey)
        }
    }

    private init() {}

    func prepare(completion: ((Bool) -> Void)? = nil) {
        if ruleList != nil {
            completion?(true)
            return
        }
        if let completion = completion {
            waiters.append(completion)
        }
        guard !isCompiling else { return }
        isCompiling = true
        let json = Self.rulesJSON()
        WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: Self.identifier,
            encodedContentRuleList: json
        ) { [weak self] list, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isCompiling = false
                self.ruleList = list
                if let error = error {
                    NSLog("[Masar] AdBlocker compile error: %@", error.localizedDescription)
                }
                let callbacks = self.waiters
                self.waiters.removeAll()
                let ok = list != nil
                callbacks.forEach { $0(ok) }
            }
        }
    }

    private static func rulesJSON() -> String {
        let domains = [
            "doubleclick.net",
            "googlesyndication.com",
            "googleadservices.com",
            "googletagservices.com",
            "googletagmanager.com",
            "adservice.google.com",
            "pagead2.googlesyndication.com",
            "ads.pubmatic.com",
            "pubmatic.com",
            "adnxs.com",
            "criteo.com",
            "criteo.net",
            "taboola.com",
            "outbrain.com",
            "revcontent.com",
            "mgid.com",
            "popads.net",
            "popcash.net",
            "propellerads.com",
            "zedo.com",
            "adform.net",
            "smartadserver.com",
            "quantserve.com",
            "scorecardresearch.com",
            "moatads.com",
            "amazon-adsystem.com",
            "advertising.com",
            "adroll.com",
            "sharethrough.com",
            "teads.tv",
            "spotxchange.com",
            "spotx.tv",
            "yieldmo.com",
            "casalemedia.com",
            "rubiconproject.com",
            "openx.net",
            "indexww.com",
            "lijit.com",
            "sovrn.com",
            "gumgum.com",
            "districtm.io",
            "adthrive.com",
            "mediavine.com",
            "ezoic.net",
            "adsterra.com",
            "hilltopads.net",
            "clickadu.com",
            "adcash.com",
            "exoclick.com",
            "juicyads.com",
            "trafficjunky.net",
            "mgid.com",
            "bidvertiser.com",
            "infolinks.com",
            "kontera.com",
            "adf.ly",
            "shorte.st",
            "ouo.io",
        ]
        var rules: [[String: Any]] = []
        var seen = Set<String>()
        let subresourceTypes = ["image", "style-sheet", "script", "font", "media", "raw", "svg-document", "popup", "ping", "other"]
        for domain in domains where seen.insert(domain).inserted {
            rules.append([
                "trigger": [
                    "url-filter": ".*",
                    "if-domain": ["*\(domain)", domain],
                    "resource-type": subresourceTypes,
                ],
                "action": ["type": "block"],
            ])
        }
        let selectors = [
            ".adsbygoogle",
            "ins.adsbygoogle",
            ".ad-banner",
            ".ad-banner-top",
            ".advertisement",
            ".advertising",
            ".ad-container",
            ".ad-wrapper",
            ".ad-slot",
            ".sponsored-content",
            ".sponsored-post",
            ".native-ad",
            "[id^=\"google_ads_iframe\"]",
            "[id^=\"div-gpt-ad\"]",
            "[id^=\"ad-slot\"]",
            "[data-ad-slot]",
            "[data-ad-client]",
            "iframe[src*=\"doubleclick.net\"]",
            "iframe[src*=\"googlesyndication.com\"]",
        ].joined(separator: ", ")
        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": ["type": "css-display-none", "selector": selectors],
        ])
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
