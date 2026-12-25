import SwiftUI
import WebKit

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var model = BrowserModel()
    @State private var editingAddress = false
    @State private var draftAddress = ""
    @State private var showBookmarks = false
    @State private var showTabs = false
    @State private var showMenu = false
    @State private var showClearedAlert = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            if model.isLoading {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }
            WebViewContainer(webView: model.webView)
                .id(model.webViewGeneration)
            bottomToolbar
        }
        .overlay(alignment: .bottom) {
            if let status = model.downloadStatus {
                Text(status)
                    .font(.subheadline).padding(.horizontal,16).padding(.vertical,10)
                    .background(.black.opacity(0.8)).foregroundColor(.white).cornerRadius(20)
                    .padding(.bottom,70)
                    .onAppear { DispatchQueue.main.asyncAfter(deadline:.now()+2.5){ model.downloadStatus=nil } }
            }
        }
        .onAppear {
            if model.currentURL == nil { model.loadHome() }
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarksView(model: model)
        }
        .sheet(isPresented: $showTabs) {
            TabsView(model: model)
        }
        .alert("打开 App？", isPresented: Binding(get: { model.pendingAppURL != nil }, set: { if !$0 { model.pendingAppURL = nil } })) {
            Button("打开") { if let u = model.pendingAppURL { UIApplication.shared.open(u) }; model.pendingAppURL = nil }
            Button("留在网页", role: .cancel) { model.pendingAppURL = nil }
        } message: { Text("这个链接想跳到 App，留在网页可以继续正常用。") }
        .alert("已清除", isPresented: $showClearedAlert) {
            Button("好", role: .cancel) {}
        } message: {
            Text("缓存、Cookie 和网站数据已全部清除。")
        }
    }

    // MARK: - 地址栏

    private var addressBar: some View {
        HStack(spacing: 8) {
            if model.isIncognito {
                Image(systemName: "eyeglasses")
                    .foregroundColor(.purple)
            } else if model.currentURL?.scheme == "https" {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            TextField("输入网址或搜索", text: editingAddress ? $draftAddress : $model.addressText)
                .textFieldStyle(.plain)
                .keyboardType(.URL)
                .autocapitalization(.none)
                .autocorrectionDisabled(true)
                .focused($addressFocused)
                .onTapGesture {
                    if !editingAddress {
                        draftAddress = model.addressText
                        editingAddress = true
                    }
                }
                .onSubmit {
                    model.load(draftAddress)
                    editingAddress = false
                    addressFocused = false
                }
            if editingAddress {
                Button("取消") {
                    editingAddress = false
                    addressFocused = false
                }
                .font(.subheadline)
            } else {
                Button {
                    if model.isLoading { model.stop() } else { model.reload() }
                } label: {
                    Image(systemName: model.isLoading ? "xmark" : "arrow.clockwise")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .liquidGlass(cornerRadius: 18)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    // MARK: - 底部工具栏

    private var bottomToolbar: some View {
        HStack {
            toolbarButton("chevron.left", enabled: model.canGoBack) { model.goBack() }
            Spacer()
            toolbarButton("chevron.right", enabled: model.canGoForward) { model.goForward() }
            Spacer()
            Image(systemName: "house")
                .font(.title3)
                .foregroundColor(.accentColor)
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
                .onTapGesture { model.loadHome() }
                .onLongPressGesture(minimumDuration: 0.45) { showBookmarks = true }
            Spacer()
            toolbarButton("arrow.down.circle") { model.scanMedia() }
            Spacer()
            toolbarButton("ellipsis.circle") { showMenu = true }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .liquidGlass(cornerRadius: 28)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .confirmationDialog("浏览器设置", isPresented: $showMenu, titleVisibility: .visible) {
            Button("标签页") { showTabs = true }
            Button("书签") { showBookmarks = true }
            Button("收藏当前页") { model.addBookmark() }
            Button(model.isIncognito ? "关闭无痕模式" : "开启无痕模式") {
                model.isIncognito.toggle()
            }
            Button(model.desktopUA ? "切换到手机版网页" : "切换到桌面版网页") {
                model.desktopUA.toggle()
            }
            Button(model.adBlockEnabled ? "关闭广告拦截" : "开启广告拦截") {
                model.adBlockEnabled.toggle()
            }
            Button("清除缓存和 Cookie", role: .destructive) {
                model.clearAllData { showClearedAlert = true }
            }
            Button("复制当前链接") {
                if let url = model.currentURL {
                    UIPasteboard.general.string = url.absoluteString
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(menuStatusText)
        }
    }

    private var menuStatusText: String {
        var parts: [String] = []
        parts.append(model.isIncognito ? "无痕：开" : "无痕：关")
        parts.append(model.desktopUA ? "桌面版" : "手机版")
        parts.append(model.adBlockEnabled ? "广告拦截：开" : "广告拦截：关")
        return parts.joined(separator: " · ")
    }

    private func toolbarButton(_ systemName: String,
                               enabled: Bool = true,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title3)
                .frame(width: 44, height: 36)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
    }
}

struct BookmarksView: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                if model.bookmarks.isEmpty {
                    Text("还没有书签，在菜单里收藏当前页")
                        .foregroundColor(.secondary)
                }
                ForEach(model.bookmarks) { bookmark in
                    Button {
                        model.load(bookmark.urlString)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bookmark.title)
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(bookmark.urlString)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        model.removeBookmark(model.bookmarks[index])
                    }
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}


struct TabsView: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            List {
                ForEach(Array(model.tabs.enumerated()), id: \.offset) { i, tab in
                    Button { model.switchTab(i); dismiss() } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tab.title?.isEmpty == false ? tab.title! : "新页面").foregroundColor(.primary).lineLimit(1)
                                Text(tab.url?.absoluteString ?? "").font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if i == model.activeTabIndex { Image(systemName: "checkmark").foregroundColor(.accentColor) }
                        }
                    }
                }
                .onDelete { offsets in offsets.forEach { model.closeTab($0) } }
            }
            .navigationTitle("页面（\(model.tabs.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { model.newTab(); dismiss() } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}

extension View {
    /// 液态玻璃：iOS 26 用系统 glassEffect，旧系统用毛玻璃兜底
    @ViewBuilder func liquidGlass(cornerRadius: CGFloat = 24) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(.white.opacity(0.35), lineWidth: 0.5))
        }
    }
}
