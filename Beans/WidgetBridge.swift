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
final class WidgetBridge {
    static let shared = WidgetBridge()

    static let albumName = "Niki Music 小组件"
    static let appGroupID = "group.com.beans.app"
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

    private init() {}

    /// 正在播放变化时调用（切歌 / 播放暂停）。相同状态去重，避免反复写相册。
    func update(song: Song, isPlaying: Bool) {
        let liked = FavoritesStore.shared.isLiked(song)
        let key = "\(song.identityKey)|\(isPlaying)|\(liked)"
        queue.async { [weak self] in
            guard let self, key != self.lastKey else { return }
            self.lastKey = key
            self.lastSong = song
            self.lastIsPlaying = isPlaying
            self.writeSharedDefaults(song: song, isPlaying: isPlaying, liked: liked)
            self.renderAndSaveCard(song: song, isPlaying: isPlaying, liked: liked)
        }
    }

    /// 收藏状态变化时刷新（仅当变化的是正在播放的歌）
    func refreshIfCurrent(song: Song) {
        queue.async { [weak self] in
            guard let self, let current = self.lastSong,
                  current.identityKey == song.identityKey else { return }
            let liked = FavoritesStore.shared.isLiked(current)
            let key = "\(current.identityKey)|\(self.lastIsPlaying)|\(liked)"
            guard key != self.lastKey else { return }
            self.lastKey = key
            self.writeSharedDefaults(song: current, isPlaying: self.lastIsPlaying, liked: liked)
            self.renderAndSaveCard(song: current, isPlaying: self.lastIsPlaying, liked: liked)
        }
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
        WidgetCenter.shared.reloadTimelines(ofKind: Self.widgetKind)
    }

    // MARK: - 相册桥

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
                        // 旧卡片只移出相簿，不删原图
                        albumChange.removeAssets(oldAssets)
                    }
                }
            } completionHandler: { _, _ in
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

            // 背景：封面高斯模糊铺满（毛玻璃底）+ 深色罩
            if let cover {
                let bg = Self.blurred(cover, radius: 42) ?? cover
                // 模糊会收缩边缘，放大一圈再画
                bg.draw(in: Self.aspectFillRect(imageSize: bg.size, in: rect.insetBy(dx: -60, dy: -60)))
            } else {
                UIColor(red: 0.16, green: 0.13, blue: 0.22, alpha: 1).setFill()
                cg.fill(rect)
            }
            UIColor.black.withAlphaComponent(0.42).setFill()
            cg.fill(rect)
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor.white.withAlphaComponent(0.28).cgColor,
                    UIColor.white.withAlphaComponent(0.04).cgColor,
                    UIColor.black.withAlphaComponent(0.18).cgColor,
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
            // 液态玻璃面板：半透明填充 + 顶部镜面高光 + 渐变描边 + 内阴影
            let panel = rect.insetBy(dx: 14, dy: 14)
            let panelPath = UIBezierPath(roundedRect: panel, cornerRadius: 56)
            UIColor.white.withAlphaComponent(0.14).setFill()
            panelPath.fill()
            cg.saveGState()
            panelPath.addClip()
            // 上半部镜面反光，下半部透出模糊封面
            let sheen = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor.white.withAlphaComponent(0.34).cgColor,
                    UIColor.white.withAlphaComponent(0.06).cgColor,
                    UIColor.white.withAlphaComponent(0.0).cgColor,
                ] as CFArray,
                locations: [0, 0.38, 0.62]
            )
            if let sheen {
                cg.drawLinearGradient(sheen, start: CGPoint(x: panel.minX, y: panel.minY),
                                      end: CGPoint(x: panel.maxX * 0.55, y: panel.maxY),
                                      options: [])
            }
            // 底部内阴影，做出玻璃厚度
            let innerShade = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor.black.withAlphaComponent(0.0).cgColor,
                    UIColor.black.withAlphaComponent(0.22).cgColor,
                ] as CFArray,
                locations: [0.72, 1]
            )
            if let innerShade {
                cg.drawLinearGradient(innerShade, start: CGPoint(x: 0, y: panel.minY),
                                      end: CGPoint(x: 0, y: panel.maxY), options: [])
            }
            cg.restoreGState()
            // 描边：上亮下暗的渐变（用两段描边近似）
            UIColor.white.withAlphaComponent(0.65).setStroke()
            panelPath.lineWidth = 2.5
            panelPath.stroke()
            let rimPath = UIBezierPath(
                roundedRect: panel.insetBy(dx: 3, dy: 3), cornerRadius: 53)
            UIColor.white.withAlphaComponent(0.18).setStroke()
            rimPath.lineWidth = 1.5
            rimPath.stroke()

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
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: titleStyle,
                ]
            )
            (song.artists as NSString).draw(
                in: CGRect(x: textX, y: 218, width: textWidth, height: 52),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 37, weight: .medium),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.78),
                    .paragraphStyle: titleStyle,
                ]
            )

            // 底部：上一首 / 播放暂停 / 下一首 / 爱心
            let symbols = [
                "backward.fill",
                isPlaying ? "pause.fill" : "play.fill",
                "forward.fill",
                liked ? "heart.fill" : "heart",
            ]
            for (index, name) in symbols.enumerated() {
                let center = CGPoint(x: buttonCentersX[index], y: buttonCenterY)
                let isPlayButton = index == 1
                // 玻璃按钮：半透明圆 + 高光描边；播放键更实
                let btnR: CGFloat = isPlayButton ? 54 : 46
                let btnRect = CGRect(x: center.x - btnR, y: center.y - btnR,
                                     width: btnR * 2, height: btnR * 2)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 6), blur: 16,
                             color: UIColor.black.withAlphaComponent(0.35).cgColor)
                UIColor.white.withAlphaComponent(isPlayButton ? 0.88 : 0.20).setFill()
                cg.fillEllipse(in: btnRect)
                cg.restoreGState()
                cg.saveGState()
                cg.addEllipse(in: btnRect)
                cg.clip()
                let btnSheen = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        UIColor.white.withAlphaComponent(isPlayButton ? 0.55 : 0.42).cgColor,
                        UIColor.white.withAlphaComponent(0.0).cgColor,
                    ] as CFArray,
                    locations: [0, 0.55]
                )
                if let btnSheen {
                    cg.drawLinearGradient(btnSheen,
                                          start: CGPoint(x: btnRect.minX, y: btnRect.minY),
                                          end: CGPoint(x: btnRect.maxX, y: btnRect.maxY),
                                          options: [])
                }
                cg.restoreGState()
                UIColor.white.withAlphaComponent(0.55).setStroke()
                cg.setLineWidth(2)
                cg.strokeEllipse(in: btnRect.insetBy(dx: 1, dy: 1))
                let config = UIImage.SymbolConfiguration(
                    pointSize: isPlayButton ? 46 : 42, weight: .semibold)
                guard let symbol = UIImage(systemName: name, withConfiguration: config) else { continue }
                let tint: UIColor
                if index == 3 {
                    tint = liked
                        ? UIColor(red: 1.0, green: 0.23, blue: 0.35, alpha: 1)
                        : UIColor.white.withAlphaComponent(0.9)
                } else {
                    tint = isPlayButton ? UIColor.black : UIColor.white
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
