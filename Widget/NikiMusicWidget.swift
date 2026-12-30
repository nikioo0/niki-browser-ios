import SwiftUI
import WidgetKit

/// Niki Music 桌面小组件：唱片装饰版。
/// 只显示正在播放的歌名/歌手/封面，点整块打开 App，无切歌按钮。
/// 数据只走 App Group，不读相册。
struct NowPlayingEntry: TimelineEntry {
    let date: Date
    var title: String = ""
    var artist: String = ""
    var coverImage: UIImage?
    var isPlaying: Bool = false
    var style: String = "transparentGlass"
    var showArtist: Bool = true
    var screenshotImage: UIImage?
    var hasData: Bool { !title.isEmpty }
}

struct NowPlayingProvider: TimelineProvider {
    static let appGroupID = "group.e7ac86606abc66f1.1"

    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: Date(), title: "正在播放的歌名", artist: "歌手名")
    }
    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(loadEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
        completion(Timeline(entries: [loadEntry()], policy: .after(next)))
    }

    private func loadEntry() -> NowPlayingEntry {
        var entry = NowPlayingEntry(date: Date())
        if let defaults = UserDefaults(suiteName: Self.appGroupID),
           let title = defaults.string(forKey: "widget.title"), !title.isEmpty {
            entry.title = title
            entry.artist = defaults.string(forKey: "widget.artist") ?? ""
            entry.isPlaying = defaults.bool(forKey: "widget.isPlaying")
            entry.style = defaults.string(forKey: "widget.style") ?? "transparentGlass"
            entry.showArtist = defaults.object(forKey: "widget.showArtist") == nil
                ? true : defaults.bool(forKey: "widget.showArtist")
        }
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupID) {
            if let data = try? Data(contentsOf: container.appendingPathComponent("widget-cover.jpg")) {
                entry.coverImage = UIImage(data: data)
            }
            if let data = try? Data(contentsOf: container.appendingPathComponent("widget-desktop-screenshot.jpg")) {
                entry.screenshotImage = UIImage(data: data)
            }
        }
        return entry
    }
}

struct NowPlayingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowPlayingEntry

    private var isLight: Bool { entry.style == "transparentGlass" || entry.style == "solidLight" }
    private var title: String { entry.hasData ? entry.title : "Niki Music" }
    private var artist: String { entry.hasData ? entry.artist : "播放一首歌后显示" }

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
            if entry.style == "transparentGlass" {
                if let shot = entry.screenshotImage {
                    Image(uiImage: shot).resizable().scaledToFill().blur(radius: 18).scaleEffect(1.15)
                }
                LinearGradient(colors: [Color(red: 0.99, green: 0.92, blue: 0.95),
                                        Color(red: 0.90, green: 0.93, blue: 0.99)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(entry.screenshotImage == nil ? 1 : 0.55)
            } else if entry.style == "solidDark" {
                Color(red: 0.16, green: 0.15, blue: 0.19)
            } else if entry.style == "solidLight" {
                Color(red: 0.94, green: 0.93, blue: 0.96)
            } else if let cover = entry.coverImage {
                Image(uiImage: cover).resizable().scaledToFill()
                    .blur(radius: entry.style == "clearCover" ? 0 : 36).scaleEffect(1.3)
                Color(red: 0.22, green: 0.20, blue: 0.24).opacity(0.45)
            } else {
                LinearGradient(colors: [Color(red: 0.99, green: 0.92, blue: 0.95),
                                        Color(red: 0.90, green: 0.93, blue: 0.99)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }

    private var content: some View {
        HStack(spacing: 14) {
            vinyl
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: family == .systemSmall ? 15 : 18, weight: .bold))
                    .foregroundStyle(isLight ? Color.black : Color.white)
                    .lineLimit(1)
                if entry.showArtist {
                    Text(artist)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle((isLight ? Color.black : Color.white).opacity(0.65))
                        .lineLimit(1)
                }
                Text("Niki Music · 点开 App")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle((isLight ? Color.black : Color.white).opacity(0.5))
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
                Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1).scaleEffect(scale)
            }
            if let cover = entry.coverImage, entry.hasData {
                Image(uiImage: cover).resizable().scaledToFill()
                    .clipShape(Circle()).scaleEffect(0.62)
            } else {
                Circle().fill(Color(red: 0.98, green: 0.75, blue: 0.85)).scaleEffect(0.62)
            }
            Circle().fill(Color.white).scaleEffect(0.09)
        }
        .frame(width: family == .systemSmall ? 64 : 104,
               height: family == .systemSmall ? 64 : 104)
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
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
    var body: some Widget { NikiMusicNowPlayingWidget() }
}
