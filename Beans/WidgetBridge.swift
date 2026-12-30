import Foundation
import UIKit
import WidgetKit

/// 桌面小组件数据桥（装饰版）。
/// 只通过 App Group 传歌名/歌手/封面，点整块打开 App。
/// 不存相册图、不删照片、不影响 App 正常使用。
struct WidgetSettings {
    enum Style: String { case transparentGlass, blurredCover, clearCover, solidDark, solidLight }
    var style: Style
    var overlayAlpha: Double
    var blurRadius: Double
    var showArtist: Bool
    static func load() -> WidgetSettings {
        let d = UserDefaults.standard
        return WidgetSettings(
            style: Style(rawValue: d.string(forKey: "widget.style") ?? "") ?? .transparentGlass,
            overlayAlpha: d.object(forKey: "widget.overlayAlpha") == nil ? 0.35 : d.double(forKey: "widget.overlayAlpha"),
            blurRadius: d.object(forKey: "widget.blurRadius") == nil ? 60 : d.double(forKey: "widget.blurRadius"),
            showArtist: d.object(forKey: "widget.showArtist") == nil ? true : d.bool(forKey: "widget.showArtist"))
    }
    var signature: String { "\(style.rawValue)|\(overlayAlpha)|\(blurRadius)|\(showArtist)" }
}

final class WidgetBridge {
    static let shared = WidgetBridge()
    static let appGroupID = "group.e7ac86606abc66f1.1"
    static let widgetKind = "NikiMusicNowPlaying"

    private let queue = DispatchQueue(label: "com.beans.widgetbridge")
    private var lastKey = ""
    private var lastSong: Song?
    private var lastIsPlaying = false
    private var refreshWork: DispatchWorkItem?
    private var lastPublishAt = Date.distantPast
    private init() {}

    static var screenshotURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("widget-desktop-screenshot.jpg")
    }
    static func saveScreenshot(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.92) else { return }
        try? data.write(to: screenshotURL, options: .atomic)
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            try? data.write(to: container.appendingPathComponent("widget-desktop-screenshot.jpg"), options: .atomic)
        }
        UserDefaults.standard.set("transparentGlass", forKey: "widget.style")
        shared.forceRefresh()
    }
    static func loadScreenshot() -> UIImage? {
        guard let data = try? Data(contentsOf: screenshotURL) else { return nil }
        return UIImage(data: data)
    }

    func update(song: Song, isPlaying: Bool) {
        let key = "\(song.identityKey)|\(isPlaying)|\(WidgetSettings.load().signature)"
        queue.async { [weak self] in
            guard let self, key != self.lastKey
                    || Date().timeIntervalSince(self.lastPublishAt) > 60 else { return }
            self.lastKey = key
            self.lastSong = song
            self.lastIsPlaying = isPlaying
            self.publish(song: song, isPlaying: isPlaying)
        }
    }

    func refreshIfCurrent(song: Song) {
        queue.async { [weak self] in
            guard let self, let current = self.lastSong,
                  current.identityKey == song.identityKey else { return }
            self.lastKey = ""
            self.publish(song: current, isPlaying: self.lastIsPlaying)
        }
    }

    func forceRefresh() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.lastKey = ""
                if let song = self.lastSong {
                    self.publish(song: song, isPlaying: self.lastIsPlaying)
                } else if let song = PlayerManager.shared.currentSong {
                    self.lastSong = song
                    self.lastIsPlaying = PlayerManager.shared.isPlaying
                    self.publish(song: song, isPlaying: self.lastIsPlaying)
                } else {
                    Self.reload()
                }
            }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    static func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func publish(song: Song, isPlaying: Bool) {
        lastPublishAt = Date()
        let settings = WidgetSettings.load()
        // 双通道：UserDefaults suite + 共享容器 JSON 文件，任一可读小组件就能更新
        if let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupID) {
            let payload: [String: Any] = [
                "title": song.name, "artist": song.artists,
                "coverURL": song.coverURL?.absoluteString ?? "",
                "isPlaying": isPlaying, "style": settings.style.rawValue,
                "showArtist": settings.showArtist,
                "updatedAt": Date().timeIntervalSince1970,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload) {
                try? data.write(to: container.appendingPathComponent("widget-nowplaying.json"),
                                options: .atomic)
            }
        }
        if let defaults = UserDefaults(suiteName: Self.appGroupID) {
            defaults.set(song.name, forKey: "widget.title")
            defaults.set(song.artists, forKey: "widget.artist")
            defaults.set(song.coverURL?.absoluteString ?? "", forKey: "widget.coverURL")
            defaults.set(isPlaying, forKey: "widget.isPlaying")
            defaults.set(Date().timeIntervalSince1970, forKey: "widget.updatedAt")
            let s = WidgetSettings.load()
            defaults.set("decorVinyl", forKey: "widget.layout")
            defaults.set(s.style.rawValue, forKey: "widget.style")
            defaults.set(s.showArtist, forKey: "widget.showArtist")
            defaults.synchronize()
        }
        // 封面写入共享容器，写完再刷新时间线，确保扩展读到新封面
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupID),
              let url = song.coverURL else {
            Self.reload()
            return
        }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data, !data.isEmpty, let image = UIImage(data: data) {
                let side: CGFloat = 400
                let scale = min(1, side / max(image.size.width, image.size.height))
                let size = CGSize(width: image.size.width * scale,
                                  height: image.size.height * scale)
                let small = UIGraphicsImageRenderer(size: size).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: size))
                }
                if let jpeg = small.jpegData(compressionQuality: 0.85) {
                    try? jpeg.write(to: container.appendingPathComponent("widget-cover.jpg"),
                                    options: .atomic)
                }
            }
            Self.reload()
        }.resume()
        Self.reload()
    }
}
