import SwiftUI

/// 远程图片：AsyncImage 薄封装，加载中/失败/空地址统一垫渐变占位
struct RemoteImage: View {
    let urlString: String?

    var body: some View {
        if let url = urlString.flatMap(URL.init(string:)) {
            AsyncImage(url: url) { phase in
                if let img = phase.image {
                    img.resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.16), Color(white: 0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "film")
                .foregroundColor(.white.opacity(0.25))
        }
    }
}
