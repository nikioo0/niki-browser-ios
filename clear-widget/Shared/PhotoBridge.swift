import Foundation
import UIKit
import Photos

/// 不靠 App Group 传照片：主 App 把选好的图存进系统相册的专用相簿，
/// 小组件扩展用 PhotoKit 读该相簿最新一张。LCsign 剥掉 App Group 也不受影响。
enum PhotoBridge {
    static let albumTitle = "透明小组件"

    // MARK: - 主 App 写入

    /// 请求照片权限并把图片存入专用相簿（相簿里只保留最新一张）。
    /// 返回 nil 表示成功，否则是给用户看的中文失败原因。
    static func saveToAlbum(_ image: UIImage) async -> String? {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "没给照片权限：去设置→隐私→照片→透明小组件，选「所有照片」再选图"
        }
        guard let data = image.jpegData(compressionQuality: 0.85) else {
            return "图片处理失败，换一张试试"
        }
        do {
            // 1. 确保相簿存在
            var album = fetchAlbum()
            if album == nil {
                var placeholder: PHObjectPlaceholder?
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumTitle)
                    placeholder = req.placeholderForCreatedAssetCollection
                }
                if let id = placeholder?.localIdentifier {
                    album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
                }
            }
            guard let album else { return "创建相簿失败，换一张图再试" }

            // 2. 清掉相簿里旧图（只移出相簿，不删原图），加入新图
            let oldAssets = PHAsset.fetchAssets(in: album, options: nil)
            try await PHPhotoLibrary.shared().performChanges {
                let assetReq = PHAssetCreationRequest.forAsset()
                assetReq.addResource(with: .photo, data: data, options: nil)
                if let collReq = PHAssetCollectionChangeRequest(for: album) {
                    if oldAssets.count > 0 { collReq.removeAssets(oldAssets) }
                    if let ph = assetReq.placeholderForCreatedAsset {
                        collReq.addAssets([ph] as NSArray)
                    }
                }
            }
            return nil
        } catch {
            return "存入相册失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 小组件读取

    static func fetchAlbum() -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", albumTitle)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }

    /// 同步读专用相簿最新一张图；没权限/没相簿/没图都返回 nil。
    static func loadLatestPhoto() -> UIImage? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        guard let album = fetchAlbum() else { return nil }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        guard let asset = PHAsset.fetchAssets(in: album, options: options).firstObject else { return nil }

        var result: UIImage?
        let reqOptions = PHImageRequestOptions()
        reqOptions.isSynchronous = true
        reqOptions.deliveryMode = .highQualityFormat
        reqOptions.isNetworkAccessAllowed = true
        reqOptions.resizeMode = .exact
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 900, height: 900),
            contentMode: .aspectFill,
            options: reqOptions
        ) { image, _ in result = image }
        return result
    }
}
