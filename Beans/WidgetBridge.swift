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
            guard let self, key != self.lastKey else { return }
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
                } else {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func publish(song: Song, isPlaying: Bool) {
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
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data, !data.isEmpty {
                try? data.write(to: container.appendingPathComponent("widget-cover.jpg"), options: .atomic)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }.resume()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
