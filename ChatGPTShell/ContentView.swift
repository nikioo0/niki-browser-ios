import SwiftUI
import AVKit

struct ContentView: View {
    @State private var index = 0
    @State private var player: AVPlayer?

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
