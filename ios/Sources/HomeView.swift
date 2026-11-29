import SwiftUI

struct FeedItem: Identifiable, Hashable {
    let id: String
    let title: String
    let vid: String?
}

/// 把核心返回的任意结构里能用的条目挖出来（骨架期先不依赖精确 schema）
enum FeedExtractor {
    static func items(in node: Any, requireVid: Bool = false) -> [FeedItem] {
        var out: [FeedItem] = []
        walk(node) { entry in
            let id = str(entry["id"]) ?? str(entry["seriesId"]) ?? ""
            let title = str(entry["title"]) ?? str(entry["name"]) ?? ""
            guard !id.isEmpty, !title.isEmpty else { return }
            let vid = str(entry["vid"]) ?? str(entry["epVid"])
            if requireVid && vid == nil { return }
            guard !out.contains(where: { $0.id == id }) else { return }
            out.append(FeedItem(id: id, title: title, vid: vid))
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

struct HomeView: View {
    @EnvironmentObject var model: CoreModel
    @State private var items: [FeedItem] = []
    @State private var loading = false
    @State private var diagText = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.ready {
                    list
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(model.statusText)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("漫剧")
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
    }

    private var list: some View {
        List(items) { item in
            NavigationLink(value: item) {
                Text(item.title).lineLimit(1)
            }
        }
        .navigationDestination(for: FeedItem.self) { item in
            DetailView(item: item)
        }
        .overlay {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Text(loading ? "加载中…" : "下拉刷新试试")
                        .foregroundColor(.secondary)
                    if !diagText.isEmpty {
                        Text(diagText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding()
            }
        }
    }

    private func reload() async {
        guard model.ready, !loading else { return }
        loading = true
        defer { loading = false }
        diagText = ""
        let home = await Lvguo.bg { Lvguo.call("home") }
        var parsed = FeedExtractor.items(in: home.data)
        if parsed.isEmpty {
            let rank = await Lvguo.bg { Lvguo.call("rank") }
            parsed = FeedExtractor.items(in: rank.data)
            if parsed.isEmpty {
                diagText = Self.diag("home", home) + "\n" + Self.diag("rank", rank)
            }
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
