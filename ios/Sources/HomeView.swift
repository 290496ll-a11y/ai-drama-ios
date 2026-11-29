import SwiftUI

struct FeedItem: Identifiable, Hashable {
    let id: String
    let title: String
    let vid: String?
    let cover: String?
}

/// 把核心返回的任意结构里能用的条目挖出来（骨架期不依赖精确 schema，字段名做多路猜测）
enum FeedExtractor {
    static let coverKeys = ["cover", "cover_url", "coverUrl", "thumb", "thumbnail",
                            "img", "image", "pic", "vertical_url", "poster"]

    static func items(in node: Any, requireVid: Bool = false) -> [FeedItem] {
        var out: [FeedItem] = []
        var seen = Set<String>()
        walk(node) { entry in
            let id = str(entry["id"]) ?? str(entry["seriesId"]) ?? ""
            let title = str(entry["title"]) ?? str(entry["name"]) ?? ""
            guard !id.isEmpty, !title.isEmpty, !seen.contains(id) else { return }
            let vid = str(entry["vid"]) ?? str(entry["epVid"])
            if requireVid && vid == nil { return }
            let cover = coverKeys.lazy.compactMap { str(entry[$0]) }.first { $0.hasPrefix("http") }
            seen.insert(id)
            out.append(FeedItem(id: id, title: title, vid: vid, cover: cover))
        }
        return out
    }

    private static func walk(_ node: Any, _ emit: ([String: Any]) -> Void) {
        if let dict = node as? [String: Any] {
            emit(dict)
            dict.values.forEach { walk($0, emit) }
        } else if let arr = node as? [Any] {
            arr.forEach { walk($0, emit) }
        }
    }

    private static func str(_ v: Any?) -> String? {
        switch v {
        case let s as String: return s.isEmpty ? nil : s
        case let n as NSNumber: return n.stringValue
        default: return nil
        }
    }
}

// MARK: - 封面卡片

struct CoverCard: View {
    let item: FeedItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            poster
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .foregroundColor(.white)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private var poster: some View {
        if let c = item.cover, let url = URL(string: c) {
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
            LinearGradient(colors: [.indigo.opacity(0.4), .purple.opacity(0.3)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "film")
                .font(.title2)
                .foregroundColor(.white.opacity(0.3))
        }
    }
}

// MARK: - 首页

enum HomeTab: String, CaseIterable {
    case recommend = "推荐"
    case rank = "排行"
}

struct HomeView: View {
    @EnvironmentObject var model: CoreModel
    @State private var tab: HomeTab = .recommend
    @State private var items: [FeedItem] = []
    @State private var loading = false
    @State private var diagText = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.ready {
                    board
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(model.statusText)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("AiDrama")
            .preferredColorScheme(.dark)
            .refreshable { await reload() }
        }
        .task {
            model.boot()
        }
        .onChange(of: model.ready) { ready in
            if ready, items.isEmpty {
                Task { await reload() }
            }
        }
        .onChange(of: tab) { _ in
            Task { await reload() }
        }
    }

    private var board: some View {
        VStack(spacing: 10) {
            Picker("板块", selection: $tab) {
                ForEach(HomeTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)

            if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 12)], spacing: 14) {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                CoverCard(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 20)
                }
            }
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(loading ? "加载中…" : "下拉刷新试试")
                    .foregroundColor(.secondary)
                    .padding(.top, 40)
                if !diagText.isEmpty {
                    Text(diagText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reload() async {
        guard model.ready, !loading else { return }
        loading = true
        defer { loading = false }
        diagText = ""
        let action = tab == .recommend ? "home" : "rank"
        let params: [String: Any] = tab == .rank ? ["board": "ranklist_hot_sc", "offset": 0] : [:]
        let result = await Lvguo.bg { Lvguo.call(action, params) }
        var parsed = FeedExtractor.items(in: result.data)
        if parsed.isEmpty {
            diagText = Self.diag(action, result)
        }
        items = parsed
    }

    private static func diag(_ name: String, _ r: LvguoResult) -> String {
        if !r.ok {
            return "\(name) 调用失败：\(r.error ?? "未知错误")"
        }
        if let d = try? JSONSerialization.data(withJSONObject: r.data, options: [.prettyPrinted]),
           let s = String(data: d, encoding: .utf8) {
            return "\(name) 返回 ok 但没挖到条目，原始 JSON：\n" + String(s.prefix(400))
        }
        return "\(name) 返回 ok，但 data 无法序列化"
    }
}
