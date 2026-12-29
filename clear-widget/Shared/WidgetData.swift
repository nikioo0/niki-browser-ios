import Foundation
import UIKit

enum SharedStore {
    static let appGroup = "group.com.xiaoyu.clearwidget"
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }
    static var photoURL: URL? { containerURL?.appendingPathComponent("widget-photo.jpg") }

    /// 本地沙盒副本（主 App 预览用）；小组件读不到这里，靠 PhotoBridge 相册桥。
    static var localPhotoURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("widget-photo.jpg")
    }
    static func savePhoto(_ image: UIImage) -> Bool {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return false }
        var ok = (try? data.write(to: localPhotoURL, options: .atomic)) != nil
        if let url = photoURL { ok = (try? data.write(to: url, options: .atomic)) != nil || ok }
        return ok
    }
    static func loadPhoto() -> UIImage? {
        // 小组件：先相册桥，再 App Group 兜底；主 App 还能读本地副本
        if let img = PhotoBridge.loadLatestPhoto() { return img }
        if let url = photoURL, let data = try? Data(contentsOf: url), let img = UIImage(data: data) { return img }
        if let data = try? Data(contentsOf: localPhotoURL) { return UIImage(data: data) }
        return nil
    }
    static var hasPhoto: Bool { loadPhoto() != nil }
}

struct ShortcutItem: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let urlString: String
    let colorHex: UInt32
    var url: URL { URL(string: urlString)! }
}

enum ShortcutCatalog {
    static let all: [ShortcutItem] = [
        .init(id: "douyin", name: "抖音", symbol: "music.note", urlString: "snssdk1128://", colorHex: 0x161823),
        .init(id: "wechat", name: "微信", symbol: "message.fill", urlString: "weixin://", colorHex: 0x07C160),
        .init(id: "netease", name: "网易云", symbol: "music.quarternote.3", urlString: "orpheus://", colorHex: 0xEC4141),
        .init(id: "muse", name: "Muse", symbol: "sparkles", urlString: "https://muse.ai", colorHex: 0x7C5CFF),
        .init(id: "qq", name: "QQ", symbol: "bubble.left.and.bubble.right.fill", urlString: "mqq://", colorHex: 0x12B7F5),
        .init(id: "bilibili", name: "哔哩哔哩", symbol: "play.tv.fill", urlString: "bilibili://", colorHex: 0xFB7299),
        .init(id: "alipay", name: "支付宝", symbol: "yensign.circle.fill", urlString: "alipay://", colorHex: 0x1677FF),
        .init(id: "taobao", name: "淘宝", symbol: "bag.fill", urlString: "taobao://", colorHex: 0xFF5000),
    ]
    static func items(ids: [String]) -> [ShortcutItem] {
        ids.compactMap { id in all.first { $0.id == id } }
    }
}

enum DateText {
    static let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    static func dateLine(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.month, .day, .weekday], from: date)
        return "\(c.month ?? 1)月\(c.day ?? 1)日 \(weekdays[(c.weekday ?? 1) - 1])"
    }
    static func timeLine(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
    static var tripDate: Date {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 31; c.hour = 8
        return Calendar.current.date(from: c) ?? Date()
    }
    static func countdownLine(now: Date) -> String {
        let seconds = tripDate.timeIntervalSince(now)
        if seconds <= 0 { return "跨年出发啦" }
        let days = Int(ceil(seconds / 86400))
        return "跨年还有 \(days) 天"
    }
}
