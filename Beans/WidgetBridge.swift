import CoreImage
import Foundation
import Photos
import UIKit
import WidgetKit

/// 桌面小组件数据桥。
///
/// LCsign 重签会剥掉 App Group entitlement，小组件扩展读不到共享容器，
/// 所以主通道是「相册桥」：把网易云中号样式（左黑胶唱片封面、右歌名歌手、
/// 底部上一首/播放/下一首/爱心、液态玻璃质感）渲染成一张卡片图，
/// 存入系统相册专用相簿「Niki Music 小组件」（只保留最新一张，旧图移出相簿），
/// 小组件扩展用 PhotoKit 读该相簿最新一张展示，按钮位置叠透明链接
/// （nikimusic://previous 等，点击打开 App 执行）。
/// 同时写一份 App Group UserDefaults 兜底：签名保留 App Group 时
/// 小组件走原生视图（更清晰），两边按更新时间取新。
struct WidgetSettings {
    enum Style: String { case transparentGlass, blurredCover, clearCover, solidDark, solidLight }
    var style: Style
    var overlayAlpha: Double
    var blurRadius: Double
    var showSkipButtons: Bool
    var showPlayButton: Bool
    var showLikeButton: Bool
    var showArtist: Bool
    var shotOffsetX: Double
    var shotOffsetY: Double
    var shotScale: Double
    var screenshotVersion: Double
    var layout: String
    static func load() -> WidgetSettings {
        let d = UserDefaults.standard
        return WidgetSettings(
            style: Style(rawValue: d.string(forKey: "widget.style") ?? "") ?? .blurredCover,
            overlayAlpha: d.object(forKey: "widget.overlayAlpha") == nil ? 0.45 : d.double(forKey: "widget.overlayAlpha"),
            blurRadius: d.object(forKey: "widget.blurRadius") == nil ? 60 : d.double(forKey: "widget.blurRadius"),
            showSkipButtons: d.object(forKey: "widget.showSkip") == nil ? true : d.bool(forKey: "widget.showSkip"),
            showPlayButton: d.object(forKey: "widget.showPlay") == nil ? true : d.bool(forKey: "widget.showPlay"),
            showLikeButton: d.object(forKey: "widget.showLike") == nil ? true : d.bool(forKey: "widget.showLike"),
            showArtist: d.object(forKey: "widget.showArtist") == nil ? true : d.bool(forKey: "widget.showArtist"),
            shotOffsetX: d.double(forKey: "widget.shotOffsetX"),
            shotOffsetY: d.object(forKey: "widget.shotOffsetY") == nil ? 0.095 : d.double(forKey: "widget.shotOffsetY"),
            shotScale: d.object(forKey: "widget.shotScale") == nil ? 1 : d.double(forKey: "widget.shotScale"),
            screenshotVersion: d.double(forKey: "widget.screenshotVersion"),
            layout: d.string(forKey: "widget.layout") ?? "controls")
    }
    var signature: String { "\(layout)|\(style.rawValue)|\(overlayAlpha)|\(blurRadius)|\(showSkipButtons)|\(showPlayButton)|\(showLikeButton)|\(showArtist)|\(shotOffsetX)|\(shotOffsetY)|\(shotScale)|\(screenshotVersion)" }
    var isLight: Bool { style == .solidLight || style == .transparentGlass }
}

final class WidgetBridge {
    static let shared = WidgetBridge()

    static let albumName = "Niki Music 小组件"
    static let appGroupID = "group.e7ac86606abc66f1.1"
    static let widgetKind = "NikiMusicNowPlaying"

    /// 卡片图尺寸（中号小组件约 2.14:1）
    static let cardSize = CGSize(width: 1072, height: 500)
    /// 底部四个按钮中心（卡片坐标），小组件叠透明链接时按比例对齐
    static let buttonCentersX: [CGFloat] = [460, 610, 760, 910]
    static let buttonCenterY: CGFloat = 392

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
        if let data = image.jpegData(compressionQuality: 0.92) {
            try? data.write(to: screenshotURL, options: .atomic)
        }
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID),
           let data = image.jpegData(compressionQuality: 0.92) {
            try? data.write(to: container.appendingPathComponent("widget-desktop-screenshot.jpg"), options: .atomic)
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "widget.screenshotVersion")
        UserDefaults.standard.set("transparentGlass", forKey: "widget.style")
        shared.forceRefresh()
    }
    static func loadScreenshot() -> UIImage? {
        guard let data = try? Data(contentsOf: screenshotURL) else { return nil }
        return UIImage(data: data)
    }

    /// 正在播放变化时调用（切歌 / 播放暂停）。相同状态去重，避免反复写相册。
    func update(song: Song, isPlaying: Bool) {
        let liked = FavoritesStore.shared.isLiked(song)
        let key = "\(song.identityKey)|\(isPlaying)|\(liked)|\(WidgetSettings.load().signature)"
        queue.async { [weak self] in
            guard let self, key != self.lastKey else { return }
            self.lastKey = key
            self.lastSong = song
            self.lastIsPlaying = isPlaying
            self.writeSharedDefaults(song: song, isPlaying: isPlaying, liked: liked)
            self.publish(song: song, isPlaying: isPlaying, liked: liked)
        }
    }

    /// 收藏状态变化时刷新（仅当变化的是正在播放的歌）
    func refreshIfCurrent(song: Song) {
        queue.async { [weak self] in
            guard let self, let current = self.lastSong,
                  current.identityKey == song.identityKey else { return }
            let liked = FavoritesStore.shared.isLiked(current)
            let key = "\(current.identityKey)|\(self.lastIsPlaying)|\(liked)|\(WidgetSettings.load().signature)"
            guard key != self.lastKey else { return }
            self.lastKey = key
            self.writeSharedDefaults(song: current, isPlaying: self.lastIsPlaying, liked: liked)
            self.publish(song: current, isPlaying: self.lastIsPlaying, liked: liked)
        }
    }

    /// 设置变化后强制重渲染当前卡片
    func forceRefresh() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.queue.async { [weak self] in
            guard let self else { return }
            self.lastKey = ""
            guard let song = self.lastSong else {
                WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
                return
            }
            let liked = FavoritesStore.shared.isLiked(song)
            self.lastKey = "\(song.identityKey)|\(self.lastIsPlaying)|\(liked)|\(WidgetSettings.load().signature)"
            self.writeSharedDefaults(song: song, isPlaying: self.lastIsPlaying, liked: liked)
            self.publish(song: song, isPlaying: self.lastIsPlaying, liked: liked)
            }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    // MARK: - App Group UserDefaults 兜底

    private func writeSharedDefaults(song: Song, isPlaying: Bool, liked: Bool) {
        guard let defaults = UserDefaults(suiteName: Self.appGroupID) else { return }
        defaults.set(song.name, forKey: "widget.title")
        defaults.set(song.artists, forKey: "widget.artist")
        defaults.set(song.coverURL?.absoluteString ?? "", forKey: "widget.coverURL")
        defaults.set(isPlaying, forKey: "widget.isPlaying")
        defaults.set(liked, forKey: "widget.liked")
        defaults.set(Date().timeIntervalSince1970, forKey: "widget.updatedAt")
        let s = WidgetSettings.load()
        defaults.set(s.layout, forKey: "widget.layout")
        defaults.set(s.style.rawValue, forKey: "widget.style")
        defaults.set(s.showArtist, forKey: "widget.showArtist")
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }

    // MARK: - 相册桥

    static var appGroupAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }

    /// App Group 可用时只写共享容器（不碰相册，关照片权限也能更新）；
    /// 不可用才走相册桥兜底。
    private func publish(song: Song, isPlaying: Bool, liked: Bool) {
        guard Self.appGroupAvailable,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) else {
            renderAndSaveCard(song: song, isPlaying: isPlaying, liked: liked)
            return
        }
        guard let url = song.coverURL else {
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind); return
        }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data { try? data.write(to: container.appendingPathComponent("widget-cover.jpg"), options: .atomic) }
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
        }.resume()
    }

    private func renderAndSaveCard(song: Song, isPlaying: Bool, liked: Bool) {
        let finish: (UIImage?) -> Void = { [weak self] cover in
            guard let self else { return }
            let card = Self.renderCard(song: song, isPlaying: isPlaying, liked: liked, cover: cover)
            self.saveCardToAlbum(card)
        }
        guard let url = song.coverURL else {
            finish(nil)
            return
        }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let cover = data.flatMap { UIImage(data: $0) }
            finish(cover)
        }.resume()
    }

    private func saveCardToAlbum(_ image: UIImage) {
        // 跨启动去重：同一张卡片不重复存
        let cardKey = lastKey
        if UserDefaults.standard.string(forKey: "widget.lastSavedCardKey") == cardKey {
            WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind); return
        }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            guard status == .authorized || status == .limited else {
                // 没给照片权限：只靠 UserDefaults 兜底，仍刷新小组件
                WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
                return
            }
            let album = Self.fetchOrCreateAlbum()
            guard let album else { return }
            let oldAssets = PHAsset.fetchAssets(in: album, options: nil)
            PHPhotoLibrary.shared().performChanges {
                let creation = PHAssetChangeRequest.creationRequestForAsset(from: image)
                if let placeholder = creation.placeholderForCreatedAsset,
                   let albumChange = PHAssetCollectionChangeRequest(for: album) {
                    albumChange.addAssets([placeholder] as NSArray)
                    if oldAssets.count > 0 {
                        // 旧卡片彻底删除，避免相册刷屏
                        PHAssetChangeRequest.deleteAssets(oldAssets)
                    }
                }
            } completionHandler: { success, _ in
                if success { UserDefaults.standard.set(cardKey, forKey: "widget.lastSavedCardKey") }
                WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
            }
        }
    }

    private static func fetchOrCreateAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", albumName)
        if let existing = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .albumRegular, options: options).firstObject {
            return existing
        }
        var placeholder: PHObjectPlaceholder?
        let semaphore = DispatchSemaphore(value: 0)
        PHPhotoLibrary.shared().performChanges {
            placeholder = PHAssetCollectionChangeRequest
                .creationRequestForAssetCollection(withTitle: albumName)
                .placeholderForCreatedAssetCollection
        } completionHandler: { _, _ in semaphore.signal() }
        semaphore.wait()
        guard let localID = placeholder?.localIdentifier else { return nil }
        return PHAssetCollection.fetchAssetCollections(
            withLocalIdentifiers: [localID], options: nil).firstObject
    }

    // MARK: - 卡片渲染（网易云中号样式）

    static func renderCard(song: Song, isPlaying: Bool, liked: Bool, cover: UIImage?) -> UIImage {
        let size = cardSize
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)

            // 背景：封面高斯模糊铺满整个小组件 + 半透明罩，毛玻璃质感
            // 无边框、无内卡片、无内边距（网易云式）
            let settings = WidgetSettings.load()
            switch settings.style {
            case .transparentGlass:
                if let shot = Self.loadScreenshot(), let cgShot = shot.cgImage {
                    // 按桌面截图对位裁切小组件所在区域，再轻模糊+白罩=透明液态玻璃
                    let w = CGFloat(cgShot.width), h = CGFloat(cgShot.height)
                    let cropW = w * 0.878 / CGFloat(max(settings.shotScale, 0.5))
                    let cropH = cropW * (size.height / size.width)
                    let cropX = min(max(w * 0.061 + CGFloat(settings.shotOffsetX) * w, 0), max(w - cropW, 0))
                    let cropY = min(max(h * CGFloat(settings.shotOffsetY), 0), max(h - cropH, 0))
                    if let cropped = cgShot.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) {
                        let img = UIImage(cgImage: cropped)
                        let bg = Self.blurred(img, radius: CGFloat(settings.blurRadius) * 0.35) ?? img
                        bg.draw(in: rect.insetBy(dx: -40, dy: -40))
                    } else {
                        UIColor(white: 0.92, alpha: 1).setFill(); cg.fill(rect)
                    }
                } else {
                    UIColor(white: 0.92, alpha: 1).setFill(); cg.fill(rect)
                }
            case .blurredCover, .clearCover:
                if let cover {
                    let bg = settings.style == .blurredCover
                        ? (Self.blurred(cover, radius: CGFloat(settings.blurRadius)) ?? cover) : cover
                    bg.draw(in: Self.aspectFillRect(imageSize: bg.size, in: rect.insetBy(dx: -80, dy: -80)))
                } else {
                    UIColor(red: 0.35, green: 0.32, blue: 0.38, alpha: 1).setFill(); cg.fill(rect)
                }
            case .solidDark:
                UIColor(red: 0.16, green: 0.15, blue: 0.19, alpha: 1).setFill(); cg.fill(rect)
            case .solidLight:
                UIColor(red: 0.94, green: 0.93, blue: 0.96, alpha: 1).setFill(); cg.fill(rect)
            }
            let overlayBase: UIColor = settings.isLight ? .white : UIColor(red: 0.22, green: 0.20, blue: 0.24, alpha: 1)
            overlayBase.withAlphaComponent(CGFloat(settings.overlayAlpha)).setFill()
            cg.fill(rect)
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor.white.withAlphaComponent(0.22).cgColor,
                    UIColor.white.withAlphaComponent(0.05).cgColor,
                    UIColor.black.withAlphaComponent(0.12).cgColor,
                ] as CFArray,
                locations: [0, 0.45, 1]
            )
            if let gradient {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            // 左：黑胶唱片（黑盘 + 封面圆标 + 中心孔）
            let vinylCenter = CGPoint(x: 208, y: size.height / 2)
            let vinylRadius: CGFloat = 168
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: 10), blur: 28,
                         color: UIColor.black.withAlphaComponent(0.45).cgColor)
            UIColor(white: 0.07, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: vinylCenter.x - vinylRadius,
                                      y: vinylCenter.y - vinylRadius,
                                      width: vinylRadius * 2, height: vinylRadius * 2))
            cg.restoreGState()
            // 唱片纹路
            for r in stride(from: vinylRadius - 12, through: 112, by: -14) {
                UIColor.white.withAlphaComponent(0.07).setStroke()
                cg.setLineWidth(2)
                cg.strokeEllipse(in: CGRect(x: vinylCenter.x - r, y: vinylCenter.y - r,
                                            width: r * 2, height: r * 2))
            }
            // 封面圆标
            let labelRadius: CGFloat = 104
            let labelRect = CGRect(x: vinylCenter.x - labelRadius,
                                   y: vinylCenter.y - labelRadius,
                                   width: labelRadius * 2, height: labelRadius * 2)
            cg.saveGState()
            cg.addEllipse(in: labelRect)
            cg.clip()
            if let cover {
                cover.draw(in: Self.aspectFillRect(imageSize: cover.size, in: labelRect))
            } else {
                UIColor(red: 0.85, green: 0.30, blue: 0.38, alpha: 1).setFill()
                cg.fill(labelRect)
            }
            cg.restoreGState()
            UIColor.white.withAlphaComponent(0.5).setStroke()
            cg.setLineWidth(2)
            cg.strokeEllipse(in: labelRect)
            // 中心孔
            UIColor.white.setFill()
            cg.fillEllipse(in: CGRect(x: vinylCenter.x - 13, y: vinylCenter.y - 13,
                                      width: 26, height: 26))

            // 右：歌名 / 歌手
            let textX: CGFloat = 424
            let textWidth = size.width - textX - 48
            let titleStyle = NSMutableParagraphStyle()
            titleStyle.lineBreakMode = .byTruncatingTail
            (song.name as NSString).draw(
                in: CGRect(x: textX, y: 92, width: textWidth, height: 130),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 56, weight: .bold),
                    .foregroundColor: settings.isLight ? UIColor.black : UIColor.white,
                    .paragraphStyle: titleStyle,
                ]
            )
            if settings.showArtist { (song.artists as NSString).draw(
                in: CGRect(x: textX, y: 218, width: textWidth, height: 52),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 37, weight: .medium),
                    .foregroundColor: (settings.isLight ? UIColor.black : UIColor.white).withAlphaComponent(0.78),
                    .paragraphStyle: titleStyle,
                ]
            ) }

            if settings.layout == "decorVinyl" {
                ("Niki Music · 点开 App" as NSString).draw(
                    in: CGRect(x: textX, y: 300, width: textWidth, height: 44),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: 32, weight: .medium),
                        .foregroundColor: (settings.isLight ? UIColor.black : UIColor.white).withAlphaComponent(0.6),
                        .paragraphStyle: titleStyle,
                    ])
            }
            // 底部：上一首 / 播放暂停 / 下一首 / 爱心
            let symbols = [
                "backward.fill",
                isPlaying ? "pause.fill" : "play.fill",
                "forward.fill",
                liked ? "heart.fill" : "heart",
            ]
            for (index, name) in symbols.enumerated() where settings.layout != "decorVinyl" {
                if (index == 0 || index == 2) && !settings.showSkipButtons { continue }
                if index == 1 && !settings.showPlayButton { continue }
                if index == 3 && !settings.showLikeButton { continue }
                let center = CGPoint(x: buttonCentersX[index], y: buttonCenterY)
                let isPlayButton = index == 1
                // 网易云式：纯图标，无圆底无描边
                let config = UIImage.SymbolConfiguration(
                    pointSize: isPlayButton ? 58 : 46, weight: .semibold)
                guard let symbol = UIImage(systemName: name, withConfiguration: config) else { continue }
                let tint: UIColor
                if index == 3 {
                    tint = liked
                        ? UIColor(red: 1.0, green: 0.23, blue: 0.35, alpha: 1)
                        : (settings.isLight ? UIColor.black : UIColor.white).withAlphaComponent(0.9)
                } else {
                    tint = settings.isLight ? UIColor.black : UIColor.white
                }
                let tinted = symbol.withTintColor(tint, renderingMode: .alwaysOriginal)
                let drawRect = CGRect(
                    x: center.x - tinted.size.width / 2,
                    y: center.y - tinted.size.height / 2,
                    width: tinted.size.width,
                    height: tinted.size.height
                )
                tinted.draw(in: drawRect)
            }
        }
    }

    private static func blurred(_ image: UIImage, radius: CGFloat) -> UIImage? {
        guard let ci = CIImage(image: image),
              let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage else { return nil }
        let context = CIContext(options: nil)
        guard let cgImage = context.createCGImage(output, from: ci.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private static func aspectFillRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }
}
