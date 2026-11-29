import SwiftUI

struct DetailView: View {
    let item: FeedItem
    @State private var episodes: [FeedItem] = []
    @State private var errorText = ""
    @State private var current: PlayTarget?

    var body: some View {
        List {
            if !errorText.isEmpty {
                Text(errorText).foregroundColor(.red).font(.footnote)
            }
            ForEach(episodes) { ep in
                Button {
                    open(ep)
                } label: {
                    Text(ep.title).foregroundColor(.primary)
                }
            }
        }
        .navigationTitle(item.title)
        .task { await load() }
        .fullScreenCover(item: $current) { target in
            PlayerView(url: target.url)
        }
    }

    private func load() async {
        let detail = await Lvguo.bg { Lvguo.call("detail", ["id": item.id]) }
        guard detail.ok else {
            errorText = "详情获取失败：\(detail.error ?? "?")"
            return
        }
        var eps = FeedExtractor.items(in: detail.data, requireVid: true)
        if eps.isEmpty {
            // 有的返回只有 id 没有 vid，就用 id 当 vid 兜底
            eps = FeedExtractor.items(in: detail.data).map {
                FeedItem(id: $0.id, title: $0.title, vid: $0.id)
            }
        }
        episodes = eps
    }

    private func open(_ ep: FeedItem) {
        errorText = ""
        Task {
            let play = await Lvguo.bg { Lvguo.call("play", ["vid": ep.vid ?? ep.id, "q": "720p"]) }
            guard play.ok else {
                errorText = "播放地址获取失败：\(play.error ?? "?")"
                return
            }
            let raw = (play.data["mediaUrl"] as? String) ?? ""
            let base = CoreModel.shared.mediaBase
            guard let url = URL(string: raw.hasPrefix("http") ? raw : base + raw) else {
                errorText = "mediaUrl 无法解析：\(raw.prefix(120))"
                return
            }
            current = PlayTarget(url: url)
        }
    }
}

struct PlayTarget: Identifiable {
    let id = UUID()
    let url: URL
}
