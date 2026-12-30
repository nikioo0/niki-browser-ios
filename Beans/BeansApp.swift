import SwiftUI
import UIKit

@main
struct BeansApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var auth = AuthStore()
    @StateObject private var player = PlayerManager.shared
    @StateObject private var theme = ThemeStore.shared
    @StateObject private var favorites = FavoritesStore.shared
    /// 免责声明确认状态：未确认前主界面在模糊层下方可见，确认后移除门禁
    @AppStorage("beans.disclaimerAccepted") private var disclaimerAccepted = true
    @AppStorage("beans.language") private var languageRaw = AppLanguage.chinese.rawValue
    @State private var showWelcome = true

    init() {
        // 闪退检测：优先初始化，检测上次异常退出并安装崩溃捕获
        _ = CrashReporter.shared
        // 主页暂停只应在设置页打开期间生效，避免异常退出后把暂停状态永久写入本地。
        UserDefaults.standard.set(false, forKey: "beans.pauseHomeRendering")
        // 个人版跳过欢迎介绍/免责引导，换 BI 重装也不再弹
        UserDefaults.standard.set(true, forKey: "beans.disclaimerAccepted")
        // 新安装默认开启高刷新率；老用户保留自己手动关闭的选择。
        HighRefreshKeeper.registerDefaults()
        HighRefreshKeeper.shared.configureFromDefaults()
        UserDefaults.standard.register(defaults: [
            "beans.uiStyle": BeansUIStyle.nativeClean.rawValue,
            "beans.coverPlayerStyle": BeansCoverPlayerStyle.appleMusic.rawValue,
            "beans.appleMusic.showVolume": false,
            "beans.homeHideUsername": true,
            "beans.homeHeaderHideSort": true,
            "beans.homeHeaderHideRefresh": true,
            PlatformPreferenceStore.hidePickerKey: true,
            "beans.homeWallpaperBlur": 0.0,
            "beans.haptics.enabled": true,
            "beans.playback.autoResumeLast": false,
            "beans.playback.autoSkipOnFailure": true
        ])
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .environmentObject(auth)
                    .environmentObject(player)
                    .environmentObject(theme)
                    .environmentObject(favorites)
                if showWelcome {
                    WelcomeAnimationView { showWelcome = false }
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
            .environment(\.locale, Locale(identifier: languageRaw))
            .onOpenURL { url in
                // 桌面小组件按钮：nikimusic://previous|toggle|next|like|nowplaying
                guard url.scheme == "nikimusic" else { return }
                switch url.host {
                case "previous":
                    player.previous()
                case "toggle":
                    player.togglePlayPause()
                case "next":
                    player.next()
                case "like":
                    if let song = player.currentSong {
                        Task { _ = await favorites.toggle(song) }
                    }
                default:
                    break
                }
            }
            .task {
                // 先让系统完成首帧，再恢复仅影响已安装用户的数据与媒体偏好。
                await Task.yield()
                player.restorePersistedPlayMode()
                player.resumePersistedPlaybackIfEnabled()
                FontManager.reinstallIfNeeded()
                theme.restoreWallpapersIfNeeded()
            }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                WidgetBridge.shared.forceRefresh()
            }
        }
    }
}


/// 欢迎动画：浅粉底、去白底图标淡入放大、欢迎使用 Niki Music，无小字
struct WelcomeAnimationView: View {
    let onFinish: () -> Void
    @State private var appeared = false
    var body: some View {
        ZStack {
            Color(red: 0.98, green: 0.96, blue: 0.97).ignoresSafeArea()
            VStack(spacing: 28) {
                Image("OnboardingLogo")
                    .resizable().scaledToFit()
                    .frame(width: 180, height: 180)
                    .blendMode(.multiply)
                    .scaleEffect(appeared ? 1 : 0.82)
                    .opacity(appeared ? 1 : 0)
                Text("欢迎使用 Niki Music")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Color(red: 0.16, green: 0.12, blue: 0.16))
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.7)) { appeared = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                withAnimation(.easeInOut(duration: 0.35)) { onFinish() }
            }
        }
        .onTapGesture { onFinish() }
    }
}
