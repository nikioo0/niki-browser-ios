import Foundation
import WebKit
import Combine

/// 广告 / 追踪域名黑名单（导航层拦截 + 内容规则双保险）
enum AdBlock {
    static let blockedHosts: [String] = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "google-analytics.com", "googletagmanager.com", "adservice.google.com",
        "pagead2.googlesyndication.com", "tpc.googlesyndication.com",
        "connect.facebook.net", "analytics.twitter.com", "ads.twitter.com",
        "amazon-adsystem.com", "adnxs.com", "adsrvr.org", "criteo.com",
        "outbrain.com", "taboola.com", "scorecardresearch.com",
        "quantserve.com", "moatads.com", "pubmatic.com", "rubiconproject.com",
        "openx.net", "smartadserver.com", "yieldmo.com", "casalemedia.com",
        "media.net", "zedo.com", "adform.net", "bidswitch.net",
        "hotjar.com", "mixpanel.com", "segment.io", "amplitude.com",
        "fullstory.com", "clarity.ms", "bat.bing.com", "ads.yahoo.com",
        "advertising.com", "adroll.com", "krxd.net", "bluekai.com",
        "exelator.com", "demdex.net", "omtrdc.net", "everesttech.net",
        "mathtag.com", "adsymptotic.com", "serving-sys.com", "flashtalking.com",
        "innovid.com", "spotxchange.com", "springserve.com", "gumgum.com",
        "sharethrough.com", "triplelift.com", "indexww.com", "sovrn.com",
        "lijit.com", "contextweb.com", "pulsepoint.com", "districtm.io",
        "33across.com", "rhythmone.com", "unrulymedia.com", "teads.tv",
        "popads.net", "popcash.net", "propellerads.com", "adsterra.com",
        "exoclick.com", "juicyads.com", "trafficjunky.net", "ero-advertising.com",
        "mgid.com", "revcontent.com", "content.ad", "adblade.com",
        "cnzz.com", "umeng.com", "talkingdata.com", "growingio.com",
        "sensorsdata.cn", "baidu.com/hm.js", "hm.baidu.com",
        "pos.baidu.com", "cpro.baidu.com", "union.baidu.com",
        "tanx.com", "alimama.com", "mmstat.com", "click.aliyun.com",
        "ad.qq.com", "e.qq.com", "gdt.qq.com", "mi.gdt.qq.com",
        "pangolin-sdk-toutiao.com", "pangle.io", "bytedance.com/api/ad",
        "inmobi.com", "vungle.com", "unityads.unity3d.com", "applovin.com",
        "chartboost.com", "ironsrc.com", "supersonicads.com", "tapjoy.com"
    ]

    static func isBlocked(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let full = (host + url.path).lowercased()
        return blockedHosts.contains { entry in
            if entry.contains("/") {
                return full.contains(entry)
            }
            return host == entry || host.hasSuffix("." + entry)
        }
    }

    /// WKContentRuleList JSON：拦截黑名单域名的全部资源加载
    static var ruleListJSON: String {
        let rules: [[String: Any]] = blockedHosts
            .filter { !$0.contains("/") }
            .map { host in
                let escaped = host.replacingOccurrences(of: ".", with: "\\.")
                return [
                    "trigger": [
                        "url-filter": "^(https?|wss?)://([^/]+\\.)?\(escaped)(/.*)?$",
                        "load-type": ["third-party"]
                    ],
                    "action": ["type": "block"]
                ]
            }
        let data = try? JSONSerialization.data(withJSONObject: rules)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}

struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var urlString: String
}

final class BrowserModel: NSObject, ObservableObject {
    @Published var addressText: String = ""
    @Published var pageTitle: String = ""
    @Published var currentURL: URL?
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var isIncognito = false {
        didSet { if oldValue != isIncognito { rebuildWebView() } }
    }
    @Published var desktopUA = false {
        didSet { applyUserAgent() }
    }
    @Published var adBlockEnabled = true {
        didSet { applyAdBlock() }
    }
    @Published var bookmarks: [Bookmark] = [] {
        didSet { saveBookmarks() }
    }
    /// WebView 实例版本号，切换无痕模式时重建
    @Published var webViewGeneration = 0

    private(set) var webView: WKWebView!
    private var ruleList: WKContentRuleList?
    private var progressObservation: NSKeyValueObservation?
    private var urlObservation: NSKeyValueObservation?
    private var titleObservation: NSKeyValueObservation?

    static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    static let desktopUAString = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    override init() {
        super.init()
        loadBookmarks()
        webView = makeWebView()
        compileRuleList()
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = isIncognito ? .nonPersistent() : .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.customUserAgent = desktopUA ? Self.desktopUAString : Self.mobileUA
        observe(wv)
        if adBlockEnabled, let ruleList {
            wv.configuration.userContentController.add(ruleList)
        }
        return wv
    }

    private func observe(_ wv: WKWebView) {
        progressObservation = wv.observe(\.estimatedProgress) { [weak self] view, _ in
            DispatchQueue.main.async {
                self?.progress = view.estimatedProgress
                self?.isLoading = view.isLoading
            }
        }
        urlObservation = wv.observe(\.url) { [weak self] view, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.currentURL = view.url
                if let url = view.url {
                    self.addressText = url.absoluteString
                }
                self.canGoBack = view.canGoBack
                self.canGoForward = view.canGoForward
            }
        }
        titleObservation = wv.observe(\.title) { [weak self] view, _ in
            DispatchQueue.main.async {
                self?.pageTitle = view.title ?? ""
            }
        }
    }

    private func rebuildWebView() {
        let lastURL = webView.url
        webView.stopLoading()
        webView = makeWebView()
        webViewGeneration += 1
        if let lastURL {
            webView.load(URLRequest(url: lastURL))
        }
    }

    private func applyUserAgent() {
        webView.customUserAgent = desktopUA ? Self.desktopUAString : Self.mobileUA
        webView.reload()
    }

    private func compileRuleList() {
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "CleanBrowserAdBlock",
            encodedContentRuleList: AdBlock.ruleListJSON
        ) { [weak self] list, _ in
            DispatchQueue.main.async {
                self?.ruleList = list
                self?.applyAdBlock()
            }
        }
    }

    private func applyAdBlock() {
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        if adBlockEnabled, let ruleList {
            controller.add(ruleList)
        }
    }

    // MARK: - 导航

    func load(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let url: URL
        if let direct = URL(string: trimmed),
           let scheme = direct.scheme, ["http", "https"].contains(scheme.lowercased()),
           direct.host != nil {
            url = direct
        } else if trimmed.contains("."), !trimmed.contains(" "),
                  let withScheme = URL(string: "https://" + trimmed),
                  withScheme.host != nil {
            url = withScheme
        } else {
            let query = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
            url = URL(string: "https://duckduckgo.com/?q=\(query)")!
        }
        webView.load(URLRequest(url: url))
    }

    func loadHome() {
        load("https://duckduckgo.com")
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() {
        if webView.url == nil { loadHome() } else { webView.reload() }
    }
    func stop() { webView.stopLoading() }

    // MARK: - 数据清理

    func clearAllData(completion: @escaping () -> Void) {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        WKWebsiteDataStore.default().removeData(
            ofTypes: types,
            modifiedSince: .distantPast
        ) {
            DispatchQueue.main.async { completion() }
        }
    }

    // MARK: - 书签

    private let bookmarksKey = "cleanbrowser.bookmarks"

    func addBookmark() {
        guard let url = webView.url else { return }
        let title = (webView.title?.isEmpty == false) ? webView.title! : url.absoluteString
        if bookmarks.contains(where: { $0.urlString == url.absoluteString }) { return }
        bookmarks.append(Bookmark(title: title, urlString: url.absoluteString))
    }

    func removeBookmark(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
    }

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            UserDefaults.standard.set(data, forKey: bookmarksKey)
        }
    }

    private func loadBookmarks() {
        guard let data = UserDefaults.standard.data(forKey: bookmarksKey),
              let decoded = try? JSONDecoder().decode([Bookmark].self, from: data) else { return }
        bookmarks = decoded
    }
}

extension BrowserModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if adBlockEnabled, let url = navigationAction.request.url, AdBlock.isBlocked(url) {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }
}

extension BrowserModel: WKUIDelegate {
    /// target=_blank 链接在当前页打开，不丢页
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}
