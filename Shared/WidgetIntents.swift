import AppIntents
import Foundation

/// 小组件按钮后台执行（AudioPlaybackIntent 在主 App 后台进程运行，不打开界面）。
/// 本文件同时编进主 App 与小组件扩展；扩展侧 perform 为空，系统会转到主 App 执行。
struct PreviousTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "上一首"
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { PlayerManager.shared.previous() }
        #endif
        return .result()
    }
}
struct TogglePlayIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "播放/暂停"
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { PlayerManager.shared.togglePlayPause() }
        #endif
        return .result()
    }
}
struct NextTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "下一首"
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { PlayerManager.shared.next() }
        #endif
        return .result()
    }
}
struct LikeTrackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "收藏"
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        if let song = await MainActor.run(body: { PlayerManager.shared.currentSong }) {
            _ = await FavoritesStore.shared.toggle(song)
        }
        #endif
        return .result()
    }
}
