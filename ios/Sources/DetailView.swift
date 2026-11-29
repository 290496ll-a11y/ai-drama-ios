import SwiftUI

struct DetailView: View {
    let item: FeedItem
    @State private var episodes: [FeedItem] = []
    @State private var errorText = ""
    @State private var loading = false
    @State private var current: PlayTarget?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                if loading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
                if !errorText.isEmpty {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(.red)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
                if !episodes.isEmpty {
                    Text("剧集 · \(episodes.count)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white.opacity(0.85))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                        ForEach(episodes) { ep in
                            Button {
                                open(ep)
                            } label: {
                                Text(ep.title)
                                    .lineLimit(1)
                                    .font(.system(size: 12))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                                    .foregroundColor(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .fullScreenCover(item: $current) { target in
            PlayerView(url: target.url)
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            posterBackdrop
                .frame(height: 210)
                .frame(maxWidth: .infinity)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.9)],
                           startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.title2.bold())
                    .foregroundColor(.white)
                if loading {
                    Text("加载剧集中…").font(.caption).foregroundColor(.white.opacity(0.7))
                } else if !episodes.isEmpty {
                    Text("共 \(episodes.count) 集 · 点选开始播放")
                        .font(.caption).foregroundColor(.white.opacity(0.7))
                }
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var posterBackdrop: some View {
        if let c = item.cover, let url = URL(string: c) {
            AsyncImage(url: url) { phase in
                if let img = phase.image {
                    img.resizable().scaledToFill()
                } else {
                    backdropFallback
                }
            }
        } else {
            backdropFallback
        }
    }

    private var backdropFallback: some View {
        LinearGradient(colors: [.indigo.opacity(0.5), .purple.opacity(0.35)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let detail = await Lvguo.bg { Lvguo.call("detail", ["id": item.id]) }
        guard detail.ok else {
            errorText = "详情获取失败：\(detail.error ?? "?")"
            return
        }
        var eps = FeedExtractor.items(in: detail.data, requireVid: true)
        if eps.isEmpty {
            // 有的返回只有 id 没有 vid，就用 id 当 vid 兜底
            eps = FeedExtractor.items(in: detail.data).map {
                FeedItem(id: $0.id, title: $0.title, vid: $0.id, cover: $0.cover)
            }
        }
        episodes = eps
        if eps.isEmpty {
            errorText = "detail 返回 ok 但没挖到剧集，稍后版本再修"
        }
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
