import SwiftUI
import AVKit
import AVFoundation

struct ContentView: View {
    @State private var index = 0
    @State private var player: AVPlayer?
    @State private var audioPlayer: AVAudioPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if index == 0 {
                imageView("pic1")
            } else if index == 1 {
                imageView("pic2")
            } else {
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea()
                        .onAppear { player.seek(to: .zero); player.play() }
                        .onDisappear { player.pause() }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            index = (index + 1) % 3
            if index == 2, player == nil,
               let url = Bundle.main.url(forResource: "video", withExtension: "mp4") {
                player = AVPlayer(url: url)
            }
        }
        .statusBarHidden(true)
        .onAppear { playAudio() }
    }

    private func playAudio() {
        guard audioPlayer == nil,
              let url = Bundle.main.url(forResource: "audio", withExtension: "m4a") else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.prepareToPlay()
            audioPlayer?.play()
        } catch {
            print("audio play failed: \(error)")
        }
    }

    private func imageView(_ name: String) -> some View {
        Group {
            if let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
               let ui = UIImage(contentsOfFile: url.path) {
                Image(uiImage: ui).resizable().scaledToFill()
            } else {
                Color.black
            }
        }
        .ignoresSafeArea()
    }
}
