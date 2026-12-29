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

    var hasNativeData: Bool { !title.isEmpty }
}

struct NowPlayingProvider: TimelineProvider {
    static let albumName = "Niki Music 小组件"
    static let appGroupID = "group.com.beans.app"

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
            if createdAt.timeIntervalSince1970 >= defaultsUpdatedAt || !entry.hasNativeData {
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

    private var background: some View {
        ZStack {
            // 毛玻璃底：封面模糊铺满，没有封面时用深紫渐变
            if let cover = entry.coverImage {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 28)
                    .scaleEffect(1.25)
                Color.black.opacity(0.38)
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.20, green: 0.16, blue: 0.30),
                        Color(red: 0.10, green: 0.09, blue: 0.16),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            glassSheen
        }
    }

    /// 液态玻璃层：半透明填充 + 左上镜面高光 + 上亮下暗描边
    private var glassSheen: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.white.opacity(0.10))
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.32),
                            Color.white.opacity(0.05),
                            Color.clear,
                        ],
                        startPoint: .topLeading,
                        endPoint: UnitPoint(x: 0.55, y: 0.75)
                    )
                )
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.70),
                            Color.white.opacity(0.18),
                            Color.white.opacity(0.35),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
                .padding(1)
        }
        .padding(6)
        .allowsHitTesting(false)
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
                glassSheen
                if family == .systemMedium || family == .systemLarge {
                    // 按钮中心与主 App 渲染坐标对齐（卡片 1072×500）
                    let fractions: [(action: String, x: CGFloat)] = [
                        (action: "previous", x: 460.0 / 1072.0),
                        (action: "toggle", x: 610.0 / 1072.0),
                        (action: "next", x: 760.0 / 1072.0),
                        (action: "like", x: 910.0 / 1072.0),
                    ]
                    ForEach(fractions, id: \.action) { item in
                        Link(destination: URL(string: "nikimusic://\(item.action)")!) {
                            Color.clear
                                .frame(width: geo.size.width * 0.14,
                                       height: geo.size.height * 0.30)
                                .contentShape(Rectangle())
                        }
                        .position(x: geo.size.width * item.x,
                                  y: geo.size.height * (392.0 / 500.0))
                    }
                }
            }
        }
    }

    // MARK: - 原生视图（App Group 可用时，网易云中号样式）

    private var nativeView: some View {
        HStack(spacing: 14) {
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
        HStack(spacing: 18) {
            controlLink("previous", systemName: "backward.fill", size: 17)
            Link(destination: URL(string: "nikimusic://toggle")!) {
                Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.88))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
                            .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                    )
            }
            controlLink("next", systemName: "forward.fill", size: 17)
            Link(destination: URL(string: "nikimusic://like")!) {
                Image(systemName: entry.liked ? "heart.fill" : "heart")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(entry.liked
                        ? Color(red: 1.0, green: 0.23, blue: 0.35)
                        : Color.white.opacity(0.9))
                    .frame(width: 36, height: 36)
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
                .background(
                    Circle()
                        .fill(Color.white.opacity(0.18))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                )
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
    }
}

@main
struct NikiMusicWidgetBundle: WidgetBundle {
    var body: some Widget {
        NikiMusicNowPlayingWidget()
    }
}
