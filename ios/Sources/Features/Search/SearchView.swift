import SwiftUI

// 搜索页：suggest 联想 + search 分页结果（海报网格）。
// 点结果用 NavigationLink(value: Series) 推详情（外层 TabRoot 已注册 destination）。
// 搜索历史存 UserDefaults，读写走 Support.swift 里 Settings 的现成方法。

private extension String {
    var trimmedForSearch: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct SearchView: View {
    let api: CoreAPI

    @State private var query = ""
    @State private var submitted = ""
    @State private var suggestions: [String] = []
    @State private var items: [Series] = []
    @State private var totalCount = 0
    @State private var hasMore = false
    @State private var page = 1
    @State private var searching = false
    @State private var errorMessage: String?
    @State private var history: [String] = Settings.searchHistoryList
    @FocusState private var fieldFocused: Bool

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    searchBar
                    if query.trimmedForSearch.isEmpty {
                        historySection
                    } else {
                        if !suggestions.isEmpty, items.isEmpty {
                            suggestionSection
                        }
                        resultSection(columns: Metrics.posterColumns(for: proxy.size.width))
                    }
                }
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Palette.background)
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task(id: query) { await refreshSuggestions() }
        .onAppear { fieldFocused = true }
        .accessibilityIdentifier("screen.search")
    }

    // MARK: 搜索框

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
            TextField("搜索剧名 / 演员", text: $query)
                .font(.system(size: 14))
                .focused($fieldFocused)
                .submitLabel(.search)
                .onSubmit { Task { await runSearch() } }
                .accessibilityIdentifier("field.search")
            if !query.isEmpty {
                Button {
                    clearAll()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(Palette.textTertiary)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.clearQuery")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .neuInset(shape: Capsule())
        .padding(.horizontal, Metrics.pagePadding)
    }

    // MARK: 历史与联想

    @ViewBuilder
    private var historySection: some View {
        if !history.isEmpty {
            SectionHeader(title: "搜索历史", actionTitle: "清除") {
                Settings.clearSearchHistory()
                history = []
            }
            ChipRow {
                ForEach(history, id: \.self) { term in
                    Chip(label: term) {
                        Task { await runSearch(term) }
                    }
                }
            }
        }
    }

    private var suggestionSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("联想词")
                .font(.system(size: 12))
                .foregroundColor(Palette.textTertiary)
                .padding(.horizontal, Metrics.pagePadding)
            ChipRow {
                ForEach(suggestions, id: \.self) { term in
                    Chip(label: term) {
                        Task { await runSearch(term) }
                    }
                }
            }
        }
    }

    // MARK: 结果

    @ViewBuilder
    private func resultSection(columns: Int) -> some View {
        if searching, items.isEmpty {
            LoadingView("正在搜索…")
        } else if let message = errorMessage, items.isEmpty {
            ErrorRetryView(message: message) {
                Task { await runSearch(submitted) }
            }
        } else if items.isEmpty, !submitted.isEmpty {
            EmptyHint(text: "没有找到「\(submitted)」相关的剧集", systemImage: "film")
        } else if !items.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "搜索结果", detail: countText)
                posterGrid(columns: columns) {
                    ForEach(items) { series in
                        NavigationLink(value: series) {
                            SeriesCard(series: series)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("card.\(series.id)")
                        .onAppear {
                            // 滑到底自动接下一页
                            if series.id == items.last?.id, hasMore, !searching {
                                Task { await loadMore() }
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
                if searching {
                    LoadingView()
                }
            }
        }
    }

    private var countText: String {
        totalCount > 0 ? "共 \(totalCount) 条" : "共 \(items.count) 条"
    }

    // MARK: 动作

    private func runSearch(_ term: String? = nil) async {
        let target = (term ?? query).trimmedForSearch
        guard !target.isEmpty else { return }
        query = target
        submitted = target
        fieldFocused = false
        searching = true
        errorMessage = nil
        suggestions = []
        do {
            let result = try await api.search(target, page: 1)
            items = result.items
            totalCount = result.total
            hasMore = result.more
            page = 1
            Settings.addSearchTerm(target)
            history = Settings.searchHistoryList
        } catch {
            errorMessage = error.localizedDescription
            items = []
            totalCount = 0
            hasMore = false
        }
        searching = false
    }

    private func loadMore() async {
        guard hasMore, !searching, !submitted.isEmpty else { return }
        searching = true
        do {
            let result = try await api.search(submitted, page: page + 1)
            let known = Set(items.map(\.id))
            let fresh = result.items.filter { !known.contains($0.id) }
            items.append(contentsOf: fresh)
            totalCount = max(totalCount, result.total)
            hasMore = result.more && !fresh.isEmpty
            page += 1
        } catch {
            // 翻页失败不打断已出的结果，滑回来会再试
        }
        searching = false
    }

    /// 联想词：输入停顿 260ms 后拉一次，避免每个按键都打核心
    private func refreshSuggestions() async {
        let term = query.trimmedForSearch
        guard !term.isEmpty else {
            suggestions = []
            return
        }
        try? await Task.sleep(nanoseconds: 260_000_000)
        guard !Task.isCancelled, term == query.trimmedForSearch else { return }
        suggestions = (try? await api.suggest(term))?.items ?? []
    }

    private func clearAll() {
        query = ""
        submitted = ""
        suggestions = []
        items = []
        totalCount = 0
        hasMore = false
        page = 1
        errorMessage = nil
        fieldFocused = true
    }
}
