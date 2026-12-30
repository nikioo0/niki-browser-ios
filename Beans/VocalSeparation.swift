import AduoerUVR
import AVFoundation
import Combine
import CoreML
import CryptoKit
import Foundation
import SwiftUI

/// 人声/伴奏 5 档滑杆（质感保留：蓝轨白胶囊按钮，左伴奏右人声）。
/// 功能：纯伴奏 / 伴奏+ / 正常 / 人声+ / 纯人声，中间正常左右各两档。
struct VocalBalanceSlider: View {
    @ObservedObject private var equalizer = BeansEqualizer.shared
    @ObservedObject private var separation = VocalSeparationManager.shared
    var labelColor: Color = .white

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                Text("伴奏").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(labelColor.opacity(0.75))
                Slider(value: Binding(
                    get: { equalizer.vocalBalance },
                    set: { equalizer.setVocalBalance($0) }
                ), in: -1...1, step: 0.5)
                Text("人声").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(labelColor.opacity(0.75))
            }
            HStack {
                ForEach(["纯伴奏", "伴奏+", "正常", "人声+", "纯人声"], id: \.self) { text in
                    Text(text).font(.system(size: 9))
                        .foregroundStyle(labelColor.opacity(
                            abs(equalizer.vocalBalance - level(for: text)) < 0.01 ? 0.95 : 0.45))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 34)
            if let status = separation.statusText {
                Text(status).font(.system(size: 10))
                    .foregroundStyle(labelColor.opacity(0.65))
            }
        }
    }

    private func level(for text: String) -> Double {
        switch text {
        case "纯伴奏": return -1
        case "伴奏+": return -0.5
        case "人声+": return 0.5
        case "纯人声": return 1
        default: return 0
        }
    }
}

/// aduoer-uvr 人声分离：整首后台分离人声/伴奏两轨，滑杆混两轨。
/// 模型 9482 约 15MB 已打包进 App bundle，装完直接用；包内缺失才走远程下载兜底。
/// 分离中/失败只提示，不影响正常播放；失败时滑杆回退简单算法。
final class VocalSeparationManager: ObservableObject {
    static let shared = VocalSeparationManager()
    @Published private(set) var statusText: String?

    private var task: Task<Void, Never>?
    private var activeSongKey: String?
    private var activeLevel: Double = 0

    private init() {}

    /// 滑杆档位变化或切歌时调用。level 0 恢复原曲。
    func apply(level: Double) {
        let player = PlayerManager.shared
        guard let song = player.currentSong, let originalURL = player.originalPlaybackURL else {
            if level != 0 { statusText = "先播放一首歌再分离" }
            return
        }
        if level == 0 {
            task?.cancel(); task = nil
            activeLevel = 0
            statusText = nil
            BeansEqualizer.shared.setSeparationActive(false)
            player.restoreOriginalPlayback()
            return
        }
        // 同歌同档已在处理/已生效不重复
        if activeSongKey == song.identityKey, activeLevel == level, task != nil { return }
        activeSongKey = song.identityKey
        activeLevel = level
        task?.cancel()
        let songKey = song.identityKey
        task = Task { [weak self] in
            await self?.run(song: song, songKey: songKey, originalURL: originalURL, level: level)
        }
    }

    /// 切歌后若滑杆不在正常档，自动对新歌分离
    func songChanged() {
        let level = BeansEqualizer.shared.vocalBalance
        activeSongKey = nil
        if level != 0 { apply(level: level) }
    }

    private func run(song: Song, songKey: String, originalURL: URL, level: Double) async {
        do {
            let dir = try cacheDirectory(for: songKey)
            let mixed = dir.appendingPathComponent("mix-\(Int(level * 2)).wav")
            if !FileManager.default.fileExists(atPath: mixed.path) {
                let vocals = dir.appendingPathComponent("vocals.wav")
                let instrumental = dir.appendingPathComponent("instrumental.wav")
                if !FileManager.default.fileExists(atPath: vocals.path) {
                    await setStatus("人声分离准备中…")
                    let modelURL = try await prepareModel()
                    try Task.checkCancellation()
                    await setStatus("正在下载歌曲分离…")
                    let input = try await downloadSong(originalURL, to: dir)
                    try Task.checkCancellation()
                    await setStatus("人声分离中…")
                    let work = dir.appendingPathComponent("work", isDirectory: true)
                    let result = try await SourceSeparator().separate(
                        input: input, directory: work, modelURL: modelURL,
                        configuration: .mdx9482,
                        progress: { [weak self] fraction in
                            Task { @MainActor in
                                self?.statusText = "人声分离中 \(Int(fraction * 100))%"
                            }
                        })
                    try Task.checkCancellation()
                    try move(result.vocals, to: vocals)
                    try move(result.instrumental, to: instrumental)
                    try? FileManager.default.removeItem(at: work)
                    try? FileManager.default.removeItem(at: input)
                }
                await setStatus("正在混合音轨…")
                try mix(vocals: vocals, instrumental: instrumental, level: level, to: mixed)
            }
            try Task.checkCancellation()
            await MainActor.run {
                guard PlayerManager.shared.currentSong?.identityKey == songKey,
                      BeansEqualizer.shared.vocalBalance == level else { return }
                BeansEqualizer.shared.setSeparationActive(true)
                statusText = nil
                PlayerManager.shared.switchToSeparatedPlayback(url: mixed)
            }
        } catch is CancellationError {
            // 切歌/回正常档取消，静默
        } catch {
            await MainActor.run {
                guard activeSongKey == songKey else { return }
                BeansEqualizer.shared.setSeparationActive(false)
                statusText = "人声分离失败，已用简单效果"
                BeansLogger.shared.log("人声分离失败：\(error.localizedDescription)", level: .info)
            }
        }
    }

    @MainActor private func setStatus(_ text: String) { statusText = text }

    private func prepareModel() async throws -> URL {
        // 优先包内模型：Xcode 编译 mlpackage 后是 mlmodelc，直接用不下载
        if let bundled = Bundle.main.url(forResource: "UVR9482FP16", withExtension: "mlmodelc") {
            return bundled
        }
        if let package = Bundle.main.url(forResource: "UVR9482FP16", withExtension: "mlpackage") {
            await setStatus("编译分离模型…")
            return try await MLModel.compileModel(at: package)
        }
        let descriptor = RemoteModelDescriptor(
            id: "mdx9482", version: "0.1.0", packageName: "UVR9482FP16.mlpackage",
            files: [
                .init(path: "Manifest.json", asset: "UVR9482FP16-manifest.json", bytes: 617,
                      sha256: "532d5c7de5ab0270672b8b181ad1ea7a18bf1dfe2ac4321653ad891dc86d65e5"),
                .init(path: "Data/com.apple.CoreML/model.mlmodel", asset: "UVR9482FP16-model.mlmodel",
                      bytes: 116252,
                      sha256: "54b11318db2d7744daf4de599f2e1642b04872265baa69e10a4c584216f4e33c"),
                .init(path: "Data/com.apple.CoreML/weights/weight.bin", asset: "UVR9482FP16-weights.bin",
                      bytes: 14850048,
                      sha256: "c58b40c6767e15c2e31be86eca74ddb72765cc169ca698559812daed0f273a1b"),
            ])
        let base = URL(string: "https://github.com/YangZxi/aduoer-uvr/releases/download/0.1.0")!
        let store = RemoteModelStore(
            directory: URL.applicationSupportDirectory.appendingPathComponent("UVRModels"))
        if let cached = try await store.cachedModelURL(for: descriptor) { return cached }
        await setStatus("首次下载分离模型约15MB…")
        return try await store.prepare(descriptor, baseURL: base) { [weak self] progress in
            Task { @MainActor in
                switch progress {
                case .downloading(let fraction):
                    self?.statusText = "下载分离模型 \(Int(fraction * 100))%"
                case .compiling:
                    self?.statusText = "编译分离模型…"
                case .ready:
                    break
                }
            }
        }
    }

    private func downloadSong(_ url: URL, to dir: URL) async throws -> URL {
        if url.isFileURL { return url }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if url.host?.contains("qq.com") == true {
            request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
            let cookie = QQMusicAuth.shared.cookieHeader
            if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        }
        let (temporary, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let destination = dir.appendingPathComponent("input.\(ext)")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    private func mix(vocals: URL, instrumental: URL, level: Double, to output: URL) throws {
        let vocalGain: Float
        let instrumentalGain: Float
        switch level {
        case -1: vocalGain = 0; instrumentalGain = 1
        case -0.5: vocalGain = 0.35; instrumentalGain = 1
        case 0.5: vocalGain = 1; instrumentalGain = 0.35
        case 1: vocalGain = 1; instrumentalGain = 0
        default: vocalGain = 1; instrumentalGain = 1
        }
        let vocalFile = try AVAudioFile(forReading: vocals)
        let instrumentalFile = try AVAudioFile(forReading: instrumental)
        let format = vocalFile.processingFormat
        let writer = try AVAudioFile(forWriting: output, settings: format.settings)
        let chunk: AVAudioFrameCount = 44_100
        while vocalFile.framePosition < vocalFile.length {
            let frames = AVAudioFrameCount(min(Int64(chunk), vocalFile.length - vocalFile.framePosition))
            guard let vocalBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                  let instrumentalBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
            else { throw URLError(.cannotCreateFile) }
            try vocalFile.read(into: vocalBuffer, frameCount: frames)
            try instrumentalFile.read(into: instrumentalBuffer, frameCount: frames)
            guard let vocalData = vocalBuffer.floatChannelData,
                  let instrumentalData = instrumentalBuffer.floatChannelData else {
                throw URLError(.cannotCreateFile)
            }
            let count = Int(vocalBuffer.frameLength)
            for channel in 0..<Int(format.channelCount) {
                for i in 0..<count {
                    let mixed = vocalData[channel][i] * vocalGain
                        + instrumentalData[channel][i] * instrumentalGain
                    vocalData[channel][i] = min(max(mixed, -1), 1)
                }
            }
            try writer.write(from: vocalBuffer)
        }
    }

    private func cacheDirectory(for songKey: String) throws -> URL {
        let hash = SHA256.hash(data: Data(songKey.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let dir = URL.applicationSupportDirectory
            .appendingPathComponent("VocalSeparation/\(hash)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func move(_ source: URL, to destination: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: source, to: destination)
    }
}
