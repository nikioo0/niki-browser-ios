import AppIntents
import Photos
import SwiftUI
import WidgetKit

/// Niki Music 桌面小组件：正在播放（网易云中号样式）。
///
/// 数据来源（LCsign 剥 App Group，按更新时间取新）：
/// 1. 相册桥：主 App 把渲染好的卡片图存入相簿「Niki Music 小组件」，
///    这里读最新一张展示，按钮位置叠透明链接，点击打开 App 执行。
/// 2. App Group UserDefaults：签名保留 App Group 时走原生视图。
/// 点击小组件任意处打开 App；上一首/播放/下一首/爱心走 nikimusic:// 链接。
struct NowPlayingEntry: TimelineEntry {
    let date: Date
    /// 相册桥卡片图（网易云中号样式已渲染在图里）
    var cardImage: UIImage?
    /// UserDefaults 原生数据
    var title: String = ""
    var artist: String = ""
    var coverImage: UIImage?
    var isPlaying: Bool = false
    var liked: Bool = false
    var layout: String = "controls"
    var style: String = "blurredCover"
    var showArtist: Bool = true
    var screenshotImage: UIImage?

    var hasNativeData: Bool { !title.isEmpty }
}

struct NowPlayingProvider: TimelineProvider {
    static let albumName = "Niki Music 小组件"
    static let appGroupID = "group.e7ac86606abc66f1.1"

    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), title: "Niki Music", artist: "点击打开")
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let entry = loadEntry()
        // 主 App 切歌/播放暂停时会主动 reloadTimelines；这里兜底 15 分钟刷新
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func loadEntry() -> NowPlayingEntry {
        var entry = NowPlayingEntry(date: Date())

        // App Group UserDefaults
        var defaultsUpdatedAt: TimeInterval = 0
        if let defaults = UserDefaults(suiteName: Self.appGroupID),
           let title = defaults.string(forKey: "widget.title"), !title.isEmpty {
            entry.title = title
            entry.artist = defaults.string(forKey: "widget.artist") ?? ""
            entry.isPlaying = defaults.bool(forKey: "widget.isPlaying")
            entry.liked = defaults.bool(forKey: "widget.liked")
            entry.layout = defaults.string(forKey: "widget.layout") ?? "controls"
            entry.style = defaults.string(forKey: "widget.style") ?? "blurredCover"
            entry.showArtist = defaults.object(forKey: "widget.showArtist") == nil ? true : defaults.bool(forKey: "widget.showArtist")
            if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) {
                if let data = try? Data(contentsOf: container.appendingPathComponent("widget-cover.jpg")) {
                    entry.coverImage = UIImage(data: data)
                }
                if let data = try? Data(contentsOf: container.appendingPathComponent("widget-desktop-screenshot.jpg")) {
                    entry.screenshotImage = UIImage(data: data)
                }
            }
            defaultsUpdatedAt = defaults.double(forKey: "widget.updatedAt")
            if let coverString = defaults.string(forKey: "widget.coverURL"),
               let coverURL = URL(string: coverString),
               let data = try? Data(contentsOf: coverURL) {
                entry.coverImage = UIImage(data: data)
            }
        }

        // 相册桥卡片图
        if let (image, createdAt) = loadAlbumCard() {
            // 哪边新用哪边；相册桥是 LCsign 下的主通道
            _ = createdAt
            if !entry.hasNativeData {
                entry.cardImage = image
            }
        }
        return entry
    }

    private func loadAlbumCard() -> (UIImage, Date)? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Self.albumName)
        guard let album = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .albumRegular, options: options).firstObject else {
            return nil
        }
        let assetOptions = PHFetchOptions()
        assetOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        assetOptions.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(in: album, options: assetOptions).firstObject else {
            return nil
        }
        let requestOptions = PHImageRequestOptions()
        requestOptions.isSynchronous = true
        requestOptions.deliveryMode = .highQualityFormat
        requestOptions.isNetworkAccessAllowed = false
        var result: UIImage?
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 1072, height: 500),
            contentMode: .aspectFill,
            options: requestOptions
        ) { image, _ in
            result = image
        }
        guard let result else { return nil }
        return (result, asset.creationDate ?? .distantPast)
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowPlayingEntry

    var body: some View {
        Group {
            if #available(iOS 17.0, *) {
                content.containerBackground(for: .widget) { background }
            } else {
                content.background(background)
            }
        }
        .widgetURL(URL(string: "nikimusic://nowplaying"))
    }

    private var isDecor: Bool { entry.layout == "decorVinyl" }
    private var isLightStyle: Bool { entry.style == "transparentGlass" || entry.style == "solidLight" }

    private var background: some View {
        // 背景铺满整个小组件：无边框、无内边距（网易云式半透明毛玻璃）
        ZStack {
            if entry.cardImage == nil, entry.style == "transparentGlass", let shot = entry.screenshotImage {
                Image(uiImage: shot).resizable().scaledToFill().blur(radius: 18).scaleEffect(1.15)
                Color.white.opacity(0.35)
                LinearGradient(colors: [Color.pink.opacity(0.25), Color.blue.opacity(0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else if let card = entry.cardImage {
                Image(uiImage: card)
                    .resizable()
                    .scaledToFill()
            } else if let cover = entry.coverImage {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 36)
                    .scaleEffect(1.3)
                Color(red: 0.22, green: 0.20, blue: 0.24).opacity(0.45)
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.22),
                        Color.white.opacity(0.05),
                        Color.black.opacity(0.12),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.42, green: 0.39, blue: 0.45),
                        Color(red: 0.28, green: 0.26, blue: 0.32),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let card = entry.cardImage {
            cardView(card)
        } else if entry.hasNativeData {
            nativeView
        } else {
            placeholderView
        }
    }

    // MARK: - 相册桥卡片图 + 透明按钮链接

    private func cardView(_ card: UIImage) -> some View {
        GeometryReader { geo in
            ZStack {
                Image(uiImage: card)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                if entry.layout != "decorVinyl", family == .systemMedium || family == .systemLarge {
                    // 按钮中心与主 App 渲染坐标对齐（卡片 1072×500）
                    // 后台执行按钮（不跳 App），位置与卡片图图标对齐
                    Group {
                        intentButton(PreviousTrackIntent(), geo: geo, x: 460.0 / 1072.0)
                        intentButton(TogglePlayIntent(), geo: geo, x: 610.0 / 1072.0)
                        intentButton(NextTrackIntent(), geo: geo, x: 760.0 / 1072.0)
                        intentButton(LikeTrackIntent(), geo: geo, x: 910.0 / 1072.0)
                    }
                }
            }
        }
    }

    private func intentButton<I: AppIntent>(_ intent: I, geo: GeometryProxy, x: CGFloat) -> some View {
        Button(intent: intent) {
            Color.clear
                .frame(width: geo.size.width * 0.14, height: geo.size.height * 0.30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: geo.size.width * x, y: geo.size.height * (392.0 / 500.0))
    }

    // MARK: - 原生视图（App Group 可用时，网易云中号样式）

    private var nativeView: some View {
        if isDecor { return AnyView(decorView) }
        return AnyView(HStack(spacing: 14) {
            vinyl
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.system(size: family == .systemSmall ? 15 : 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(entry.artist)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                if family != .systemSmall {
                    Spacer(minLength: 6)
                    controls
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16))
    }

    private var decorView: some View {
        HStack(spacing: 14) {
            vinyl
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.system(size: family == .systemSmall ? 15 : 18, weight: .bold))
                    .foregroundStyle(isLightStyle ? Color.black : Color.white)
                    .lineLimit(1)
                if entry.showArtist {
                    Text(entry.artist)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle((isLightStyle ? Color.black : Color.white).opacity(0.65))
                        .lineLimit(1)
                }
                Text("Niki Music · 点开 App")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle((isLightStyle ? Color.black : Color.white).opacity(0.5))
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private var vinyl: some View {
        ZStack {
            Circle().fill(Color(white: 0.07))
            ForEach([0.92, 0.84, 0.76], id: \.self) { scale in
                Circle()
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                    .scaleEffect(scale)
            }
            if let cover = entry.coverImage {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .clipShape(Circle())
                    .scaleEffect(0.62)
            } else {
                Circle()
                    .fill(Color(red: 0.85, green: 0.30, blue: 0.38))
                    .scaleEffect(0.62)
            }
            Circle().fill(Color.white).scaleEffect(0.09)
        }
        .frame(width: family == .systemSmall ? 64 : 104,
               height: family == .systemSmall ? 64 : 104)
        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
    }

    private var controls: some View {
        HStack(spacing: 26) {
            Button(intent: PreviousTrackIntent()) {
                Image(systemName: "backward.fill").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 38, height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(intent: TogglePlayIntent()) {
                Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(intent: NextTrackIntent()) {
                Image(systemName: "forward.fill").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 38, height: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(intent: LikeTrackIntent()) {
                Image(systemName: entry.liked ? "heart.fill" : "heart")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(entry.liked
                        ? Color(red: 1.0, green: 0.23, blue: 0.35)
                        : Color.white.opacity(0.9))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
        }
    }

    private func controlLink(_ action: String, systemName: String, size: CGFloat) -> some View {
        Link(destination: URL(string: "nikimusic://\(action)")!) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
    }

    private var placeholderView: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text("Niki Music")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
            Text("播放一首歌后显示")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }
}

struct NikiMusicNowPlayingWidget: Widget {
    let kind = "NikiMusicNowPlaying"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Niki Music 正在播放")
        .description("显示正在播放的歌曲，点击打开 App")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct NikiMusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        NikiMusicNowPlayingWidget()
    }
}
