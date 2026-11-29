import AVKit
import SwiftUI

/// 全屏播放核心内嵌 HTTP 服务的解密流（127.0.0.1 loopback，需 NSAllowsLocalNetworking）
struct PlayerView: View {
    let url: URL

    var body: some View {
        PlayerContainer(url: url)
            .ignoresSafeArea()
    }
}

struct PlayerContainer: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        let player = AVPlayer(url: url)
        vc.player = player
        player.play()
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}
