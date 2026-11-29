import SwiftUI

@MainActor
final class SearchModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var suggestions: [String] = []
    @Published private(set) var results: [Series] = []
    @Published private(set) var searched = false
    @Published private(set) var loading = false
    @Published private(set) var more = false
    @Published private(set) var errorMessage: String?
    /// 热搜榜，用来当"大家都在看"
    @Published private(set) var hot: [Series] = []
    @Published private(set) var history: [String] = Settings.searchHistoryList

    private let api: CoreAPI
    private var page = 1
    private var generation = 0
    private var suggestTask: Task<Void, Never>?

    init(api: CoreAPI) {
        self.api = api
    }

    func onAppear() async {
        guard hot.isEmpty else { return }
        if let board = try? await api.rank(board: "ranklist_hot_search_sc") {
            hot = board.items
        }
    }

    /// 输入时联想，250ms 防抖
    func queryChanged(_ text: String) async {
        suggestTask?.cancel()
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            suggestions = []
            return
        }
        let api = self.api
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let list = (try? await api.suggest(keyword))?.items ?? []
            guard !Task.isCancelled else { return }
            suggestions = list
        }
    }

    func search(_ term: String) async {
        let keyword = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        query = keyword
        Settings.addSearchTerm(keyword)
        history = Settings.searchHistoryList
        suggestions = []
        searched = true
        generation += 1
        let gen = generation
        loading = true
        errorMessage = nil
        results = []
        do {
            let found = try await api.search(keyword, page: 1)
            guard gen == generation else { return }
            results = found.items
            page = 1
            more = found.more
        } catch {
            guard gen == generation else { return }
            errorMessage = error.localizedDescription
        }
        if gen == generation {
            loading = false
        }
    }

    func loadMore() async {
        guard !loading, more else { return }
        let api = self.api
        generation += 1
        let gen = generation
        let nextPage = page + 1
        let known = Set(results.map(\.id))
        loading = true
        do {
            let found = try await api.search(query, page: nextPage)
            guard gen == generation else { return }
            let fresh = found.items.filter { !known.contains($0.id) }
            results += fresh
            page = nextPage
            more = found.more && !fresh.isEmpty
        } catch {
            // 翻页失败不打扰
        }
        if gen == generation {
            loading = false
        }
    }

    func clearHistory() {
        Settings.clearSearchHistory()
        history = []
    }

    func backToStart() {
        suggestTask?.cancel()
        suggestions = []
        searched = false
        results = []
        errorMessage = nil
        query = ""
    }
}

@MainActor
struct SearchView: View {
    @StateObject private var model: SearchModel
    @FocusState private var focused: Bool

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: SearchModel(api: api))
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            content
        }
        .background(Palette.background)
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.onAppear() }
        .onAppear {
            // 等转场结束再弹键盘，不然键盘会把导航栏顶乱
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
        }
        .accessibilityIdentifier("screen.search")
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
                TextField("剧名 / 演员", text: $model.query)
                    .focused($focused)
                    .submitLabel(.search)
                    .foregroundColor(Palette.text)
                    .onSubmit { Task { await model.search(model.query) } }
                    .onChange(of: model.query) { text in
                        Task { await model.queryChanged(text) }
                    }
                    .accessibilityIdentifier("field.search")
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        model.backToStart()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("button.clearQuery")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .neuInset(shape: Capsule())
            Button {
                focused = false
                Task { await model.search(model.query) }
            } label: {
                Text("搜索")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.ink)
                    .padding(.horizontal, 20)
                    .frame(height: 40)
                    .neuSelected(shape: Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("button.submitSearch")
        }
        .padding(.horizontal, Metrics.pagePadding)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if model.searched {
                    resultsSection
                } else if !model.suggestions.isEmpty {
                    suggestionsSection
                } else {
                    if !model.history.isEmpty { historySection }
                    if !model.hot.isEmpty { hotSection }
                }
            }
            .padding(.vertical, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var resultsSection: some View {
        GeometryReader { proxy in
            VStack(alignment: .leading, spacing: 14) {
                if model.results.isEmpty {
                    if model.loading {
                        LoadingView(text: "正在搜索…")
                    } else if let message = model.errorMessage {
                        ErrorRetryView(message: message) {
                            Task { await model.search(model.query) }
                        }
                    } else {
                        EmptyHint(text: "没找到“\(model.query)”相关的剧集，换个关键词试试", systemImage: "magnifyingglass")
                    }
                } else {
                    Text("找到 \(model.results.count) 部\(model.more ? "以上" : "")")
                        .font(.system(size: 13))
                        .foregroundColor(Palette.textTertiary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.cardSpacing),
                                             count: Metrics.posterColumns(for: proxy.size.width)),
                              spacing: 18) {
                        ForEach(model.results) { series in
                            NavigationLink(value: series) {
                                SeriesCard(series: series, subtitle: series.tags.prefix(3).joined(separator: " · "))
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityIdentifier("card.\(series.id)")
                            .onAppear {
                                if series.id == model.results.last?.id {
                                    Task { await model.loadMore() }
                                }
                            }
                        }
                    }
                    if model.loading { LoadingView() }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.suggestions, id: \.self) { word in
                Button {
                    Task { await model.search(word) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14))
                            .foregroundColor(Palette.textTertiary)
                        Text(word)
                            .font(.system(size: 15))
                            .foregroundColor(Palette.text)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, Metrics.pagePadding)
                    .padding(.vertical, 12)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("suggestion.\(word)")
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "搜索历史", actionTitle: "清除") {
                model.clearHistory()
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(model.history, id: \.self) { word in
                    Chip(label: word) {
                        Task { await model.search(word) }
                    }
                }
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
    }

    private var hotSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "大家都在看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Metrics.cardSpacing) {
                    ForEach(model.hot) { series in
                        NavigationLink(value: series) {
                            SeriesCard(series: series, width: 114, showsRank: true)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("card.\(series.id)")
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
        }
    }
}
