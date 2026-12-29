import WidgetKit
import SwiftUI
import AppIntents

enum WidgetStyle: String, AppEnum {
    case countdown, photo, shortcuts, clock
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "样式"
    static var caseDisplayRepresentations: [WidgetStyle: DisplayRepresentation] = [
        .countdown: "日期倒计时",
        .photo: "照片",
        .shortcuts: "App快捷方式",
        .clock: "透明时钟",
    ]
}

enum ShortcutSet: String, AppEnum {
    case common, social, shopping
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "快捷方式组合"
    static var caseDisplayRepresentations: [ShortcutSet: DisplayRepresentation] = [
        .common: "抖音 微信 网易云 Muse",
        .social: "微信 QQ 抖音 哔哩哔哩",
        .shopping: "支付宝 淘宝 微信 抖音",
    ]
    var ids: [String] {
        switch self {
        case .common: return ["douyin", "wechat", "netease", "muse"]
        case .social: return ["wechat", "qq", "douyin", "bilibili"]
        case .shopping: return ["alipay", "taobao", "wechat", "douyin"]
        }
    }
}

struct ConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "透明小组件"
    static var description = IntentDescription("选样式、透明和快捷方式组合")

    @Parameter(title: "样式", default: .countdown)
    var style: WidgetStyle

    @Parameter(title: "透明背景", default: true)
    var transparent: Bool

    @Parameter(title: "快捷方式组合", default: .common)
    var shortcutSet: ShortcutSet
}

struct Entry: TimelineEntry {
    let date: Date
    let configuration: ConfigurationIntent
    var photo: UIImage? = nil
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), configuration: ConfigurationIntent())
    }
    func snapshot(for configuration: ConfigurationIntent, in context: Context) async -> Entry {
        Entry(date: Date(), configuration: configuration, photo: SharedStore.loadPhoto())
    }
    func timeline(for configuration: ConfigurationIntent, in context: Context) async -> Timeline<Entry> {
        let now = Date()
        let photo = SharedStore.loadPhoto()
        var entries: [Entry] = []
        for minute in stride(from: 0, through: 60, by: 15) {
            entries.append(Entry(date: now.addingTimeInterval(TimeInterval(minute * 60)),
                                 configuration: configuration, photo: photo))
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

struct ClearWidgetEntryView: View {
    var entry: Entry
    @Environment(\.widgetFamily) var family

    private var transparent: Bool { entry.configuration.transparent }
    private var textColor: Color { transparent ? .white : .primary }
    private var subColor: Color { transparent ? .white.opacity(0.85) : .secondary }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Halo(enabled: transparent))
            .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var background: some View {
        if entry.configuration.style == .photo, let photo = entry.photo {
            Image(uiImage: photo).resizable().scaledToFill()
        } else if transparent {
            Color.clear
        } else {
            LinearGradient(colors: [Color(hex: 0x2B3A67), Color(hex: 0x496A9C)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    @ViewBuilder private var content: some View {
        switch entry.configuration.style {
        case .countdown: countdownView
        case .photo: photoView
        case .shortcuts: shortcutsView
        case .clock: clockView
        }
    }

    private var countdownView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DateText.dateLine(entry.date))
                .font(.headline).foregroundStyle(textColor)
            Text(DateText.timeLine(entry.date))
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(textColor)
            Text(DateText.countdownLine(now: entry.date))
                .font(.subheadline.bold()).foregroundStyle(Color(hex: 0xFFD166))
            Text("丰顺温泉 · 跨年")
                .font(.caption).foregroundStyle(subColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
    }

    private var photoView: some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer()
            if entry.photo != nil {
                Text(DateText.dateLine(entry.date))
                    .font(.subheadline.bold()).foregroundStyle(.white)
                Text(DateText.countdownLine(now: entry.date))
                    .font(.caption.bold()).foregroundStyle(Color(hex: 0xFFD166))
            } else {
                Text("打开 App 选图片")
                    .font(.headline).foregroundStyle(textColor)
                Text("选好就是照片小组件")
                    .font(.caption).foregroundStyle(subColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(4)
    }

    private var shortcutsView: some View {
        let items = ShortcutCatalog.items(ids: entry.configuration.shortcutSet.ids)
        let columns = family == .systemSmall ? 2 : 4
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: columns), spacing: 10) {
            ForEach(items) { item in
                Link(destination: item.url) {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(Color(hex: item.colorHex))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Text(item.name)
                            .font(.caption2).foregroundStyle(textColor)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(4)
    }

    private var clockView: some View {
        VStack(spacing: 2) {
            Text(DateText.timeLine(entry.date))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(textColor)
            Text(DateText.dateLine(entry.date))
                .font(.subheadline).foregroundStyle(subColor)
        }
    }
}

struct Halo: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.compositingGroup()
                .shadow(color: .black.opacity(0.45), radius: 3)
        } else {
            content
        }
    }
}

struct ClearWidget: Widget {
    let kind: String = "ClearWidget"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ConfigurationIntent.self, provider: Provider()) { entry in
            ClearWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("透明小组件")
        .description("日期倒计时、照片、App快捷方式、透明时钟")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct ClearWidgetBundle: WidgetBundle {
    var body: some Widget { ClearWidget() }
}
