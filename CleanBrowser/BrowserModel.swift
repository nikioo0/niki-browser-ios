import Foundation
import WebKit
import Combine
import Photos
import UIKit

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
    @Published var downloadStatus: String?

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
        config.userContentController.add(self, name: "mediaDL")
        config.userContentController.addUserScript(WKUserScript(source: Self.injectedJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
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
            url = URL(string: "https://cn.bing.com/search?q=\(query)")!
        }
        webView.load(URLRequest(url: url))
    }

    func loadHome() {
        webView.loadHTMLString(Self.homeHTML, baseURL: URL(string: "https://cn.bing.com"))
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
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        let scheme = (url.scheme ?? "").lowercased()
        // 拦截跳 App：非 http(s) 协议、App Store 链接一律不跳
        if !["http", "https", "about", "data", "blob"].contains(scheme) {
            decisionHandler(.cancel); return
        }
        if let host = url.host?.lowercased(),
           ["apps.apple.com", "itunes.apple.com", "appsto.re"].contains(host) {
            decisionHandler(.cancel); return
        }
        if adBlockEnabled, AdBlock.isBlocked(url) {
            decisionHandler(.cancel); return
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


// MARK: - 媒体下载 + 页面注入
extension BrowserModel: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mediaDL",
              let body = message.body as? [String: Any],
              let urlString = body["url"] as? String,
              let url = URL(string: urlString) else { return }
        downloadMedia(url: url, referer: webView.url?.absoluteString)
    }

    func downloadMedia(url: URL, referer: String?) {
        downloadStatus = "正在下载…"
        var req = URLRequest(url: url)
        req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        URLSession.shared.downloadTask(with: req) { [weak self] tmp, resp, err in
            guard let self else { return }
            guard let tmp, err == nil else {
                DispatchQueue.main.async { self.downloadStatus = "下载失败，链接可能已失效" }
                return
            }
            let ext = url.pathExtension.lowercased()
            let mime = resp?.mimeType ?? ""
            let isVideo = ["mp4","mov","m4v","webm"].contains(ext) || mime.hasPrefix("video")
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + (ext.isEmpty ? (isVideo ? "mp4" : "jpg") : ext))
            try? FileManager.default.moveItem(at: tmp, to: dest)
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    DispatchQueue.main.async { self.downloadStatus = "没给相册权限，文件在临时目录" }
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    if isVideo {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: dest)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: dest)
                    }
                }) { ok, _ in
                    DispatchQueue.main.async {
                        self.downloadStatus = ok ? "已保存到相册" : "保存失败，格式可能不支持"
                    }
                }
            }
        }.resume()
    }

    static let homeHTML = """
    <!doctype html><html><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1">
    <style>body{font-family:-apple-system;background:#fff;color:#111;text-align:center;padding-top:22vh}
    h1{font-size:28px;font-weight:600}form{margin:24px 20px}
    input{width:100%;box-sizing:border-box;padding:14px 18px;font-size:17px;border:1px solid #ddd;border-radius:24px;outline:none}
    p{color:#999;font-size:13px}</style></head><body>
    <h1>Nikari</h1>
    <form action="https://cn.bing.com/search" method="get">
    <input name="q" placeholder="搜索或输入网址" autocapitalize="none"></form>
    <p>无广告 · 不跳 App · 右下角按钮下载图片视频</p>
    </body></html>
    """

    static let injectedJS = #"""
    (function(){
      // 去掉 App 推广横幅
      var m=document.querySelector('meta[name="apple-itunes-app"]'); if(m)m.remove();
      function clean(){
        document.querySelectorAll('a,div,section').forEach(function(el){
          var t=(el.innerText||'').trim();
          if(t.length<40 && /Download on the App Store|在 App Store 下载|打开App|App内打开|立即打开/.test(t)){
            var a=el.closest('a')||el; a.style.display='none';
          }
        });
      }
      clean(); setInterval(clean,2000);
      // 媒体下载按钮
      if(document.getElementById('cb-dl-btn'))return;
      var btn=document.createElement('div'); btn.id='cb-dl-btn'; btn.textContent='⬇';
      btn.style.cssText='position:fixed;right:14px;bottom:90px;z-index:2147483647;width:46px;height:46px;border-radius:23px;background:rgba(0,122,255,.92);color:#fff;font-size:22px;line-height:46px;text-align:center;box-shadow:0 2px 10px rgba(0,0,0,.3)';
      document.body.appendChild(btn);
      btn.onclick=function(){
        var items=[],seen={};
        document.querySelectorAll('video').forEach(function(v){
          var u=v.currentSrc||v.src; if(!u){var s=v.querySelector('source'); if(s)u=s.src;}
          if(u&&u.indexOf('blob:')!==0&&!seen[u]){seen[u]=1;items.push({url:u,type:'video',thumb:v.poster||''});}
        });
        document.querySelectorAll('img').forEach(function(im){
          var u=im.currentSrc||im.src;
          if(u&&u.indexOf('data:')!==0&&im.naturalWidth>=200&&!seen[u]){seen[u]=1;items.push({url:u,type:'image',thumb:u});}
        });
        var old=document.getElementById('cb-dl-panel'); if(old)old.remove();
        var panel=document.createElement('div'); panel.id='cb-dl-panel';
        panel.style.cssText='position:fixed;inset:auto 0 0 0;max-height:65vh;overflow:auto;z-index:2147483647;background:#fff;border-radius:16px 16px 0 0;box-shadow:0 -4px 24px rgba(0,0,0,.25);padding:14px;font-family:-apple-system';
        var html='<div style="display:flex;justify-content:space-between;align-items:center"><b>本页媒体（'+items.length+'）</b><span id="cb-dl-close" style="font-size:20px;padding:4px 10px">✕</span></div>';
        if(!items.length)html+='<p style="color:#888">没扫到可下载的图片/视频。流媒体（直播/加密分片）下不了。</p>';
        items.forEach(function(it,i){
          html+='<div style="display:flex;gap:10px;align-items:center;padding:8px 0;border-bottom:1px solid #eee">'
            +(it.thumb?'<img src="'+it.thumb+'" style="width:64px;height:48px;object-fit:cover;border-radius:8px">':'<div style="width:64px;height:48px;background:#eee;border-radius:8px;text-align:center;line-height:48px">🎬</div>')
            +'<div style="flex:1;font-size:12px;color:#555;word-break:break-all">'+(it.type==='video'?'视频':'图片')+' '+it.url.slice(0,80)+'</div>'
            +'<button data-i="'+i+'" class="cb-dl-one" style="background:#007aff;color:#fff;border:0;border-radius:16px;padding:8px 14px;font-size:14px">下载</button></div>';
        });
        panel.innerHTML=html; document.body.appendChild(panel);
        document.getElementById('cb-dl-close').onclick=function(){panel.remove();};
        panel.querySelectorAll('.cb-dl-one').forEach(function(b){
          b.onclick=function(){var it=items[+b.dataset.i]; b.textContent='下载中';
            window.webkit.messageHandlers.mediaDL.postMessage({url:it.url,type:it.type});};
        });
      };
    })();
    """#
}
