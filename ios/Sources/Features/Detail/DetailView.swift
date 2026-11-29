import SwiftUI

// 详情页：hero 头图 + 剧名与数据 + 简介 + 剧集号格矩阵。
// 点集 → AppState.play(detail:from:resumeMs:) 设置 playback，
// 外层 fullScreenCover(item: $app.playback) 弹出 PlayerView（真正的播放地址在播放器里解析）。
// 这里额外用 play(prefetch: true) 预热选中的那集，让核心提前解析，进播放器更快。

@MainActor
final class DetailModel: ObservableObject {
    @Published private(set) var response: DetailResponse?
    @Published private(set) var loading = false
    @Published private(set) var errorMessage: String?

    private let api: CoreAPI
    private let seriesId: String

    init(api: CoreAPI, seriesId: String) {
        self.api = api
        self.seriesId = seriesId
    }

    func loadIfNeeded() async {
        guard response == nil else { return }
        await reload()
    }

    func reload() async {
        loading = true
        errorMessage = nil
        do {
            response = try await api.detail(id: seriesId)
        } catch {
            errorMessage = error.localizedDescription
        }
        loading = false
    }
}

struct DetailView: View {
    let series: Series
    let api: CoreAPI

    @EnvironmentObject var app: AppState
    @StateObject private var model: DetailModel
    @State private var introExpanded = false
    @State private var reserved = false

    init(series: Series, api: CoreAPI) {
        self.series = series
        self.api = api
        _model = StateObject(wrappedValue: DetailModel(api: api, seriesId: series.id))
    }

    /// 核心没返回详情时退回列表带来的信息，保证页面始终可渲染
    private var detail: Detail {
        model.response?.detail ?? Detail(id: series.id, title: series.title, cover: series.cover, intro: series.intro)
    }

    private var heroCover: String {
        detail.cover.isEmpty ? series.cover : detail.cover
    }

    private var progress: HistoryEntry? { model.response?.progress }

    private var progressIndex: Int {
        if let index = progress?.episodeIndex, index > 0 { return index }
        return Settings.lastEpisode(of: series.id)
    }

    private var isFavoriteNow: Bool { app.isFavorite(detail.id) }

    private var reservedNow: Bool { reserved || (model.response?.reserved ?? false) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                titleBlock
                actionRow
                introBlock
                episodeSection
            }
            .padding(.bottom, 32)
        }
        .background(Palette.background.ignoresSafeArea())
        .navigationTitle(series.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            await model.loadIfNeeded()
            reserved = model.response?.reserved ?? false
        }
        .accessibilityIdentifier("screen.detail")
    }

    // MARK: 头图

    private var hero: some View {
        RemoteImage(urlString: heroCover, preset: .large)
            .frame(height: 320)
            .frame(maxWidth: .infinity)
            .overlay(
                LinearGradient(colors: [.clear, Palette.background],
                               startPoint: UnitPoint(x: 0.5, y: 0.45),
                               endPoint: .bottom)
            )
            .overlay(alignment: .bottomLeading) {
                if series.episodes > 0 {
                    Text("全 \(series.episodes) 集")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.onVideo)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(.black.opacity(0.45)))
                        .padding(14)
                }
            }
    }

    // MARK: 标题与数据

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(detail.title.isEmpty ? series.title : detail.title)
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(Palette.text)
            HStack(alignment: .center, spacing: 18) {
                stat(value: detail.rating, label: "评分")
                stat(value: detail.heat, label: "热度")
                stat(value: Format.plays(detail.plays), label: "播放")
                stat(value: detail.count > 0 ? "\(detail.count)" : "", label: "全集")
            }
            if !series.category.isEmpty {
                Text(series.category)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    @ViewBuilder
    private func stat(value: String, label: String) -> some View {
        if !value.isEmpty {
            VStack(spacing: 2) {
                Text(value)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Palette.cream)
                Text(label)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.textTertiary)
            }
        }
    }

    // MARK: 动作

    private var playTitle: String {
        progressIndex > 0 ? "续播 第\(progressIndex)集" : "立即播放"
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            PillButton(title: playTitle, systemImage: "play.fill", prominent: true) {
                playNow()
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("button.play")

            PillButton(title: isFavoriteNow ? "已收藏" : "收藏",
                       systemImage: isFavoriteNow ? "heart.fill" : "heart") {
                Task { _ = await app.toggleFavorite(series) }
            }
            .accessibilityIdentifier("button.favorite")

            PillButton(title: reservedNow ? "已预约" : "预约",
                       systemImage: reservedNow ? "bell.fill" : "bell") {
                toggleReservation()
            }
            .accessibilityIdentifier("button.reserve")
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    private func playNow() {
        let start = progressIndex > 0 ? progressIndex : 1
        let resume: Int? = (progress?.episodeIndex == start && (progress?.positionMs ?? 0) > 0)
            ? progress?.positionMs
            : nil
        app.play(detail, from: start, resumeMs: resume)
    }

    private func toggleReservation() {
        let adding = !reservedNow
        reserved = adding
        Task {
            do {
                _ = try await api.setReservation(seriesId: detail.id, add: adding)
                app.showToast(adding ? "预约成功，上线会提醒你" : "已取消预约")
            } catch {
                reserved = !adding
                app.showToast(error.localizedDescription)
            }
        }
    }

    // MARK: 简介

    @ViewBuilder
    private var introBlock: some View {
        let text = detail.intro.isEmpty ? series.intro : detail.intro
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "简介")
                Text(text)
                    .font(.system(size: 13))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(introExpanded ? nil : 3)
                    .onTapGesture { introExpanded.toggle() }
                    .padding(.horizontal, Metrics.pagePadding)
            }
        }
    }

    // MARK: 剧集

    /// 核心返回了剧集用剧集；只有总集数时退化为序号格子（vid 由播放器拿详情兜底）
    private var episodeCells: [(index: Int, vid: String)] {
        let episodes = detail.episodes
        if !episodes.isEmpty {
            return episodes.map { (index: $0.index, vid: $0.vid) }
        }
        if detail.count > 0 {
            return (1...min(detail.count, 300)).map { (index: $0, vid: "") }
        }
        if series.episodes > 0 {
            return (1...min(series.episodes, 300)).map { (index: $0, vid: "") }
        }
        return []
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "选集", detail: episodeCells.isEmpty ? "" : "共 \(episodeCells.count) 集")
            if episodeCells.isEmpty {
                if model.loading {
                    LoadingView("正在加载剧集…")
                } else if let message = model.errorMessage {
                    ErrorRetryView(message: message) {
                        Task { await model.reload() }
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 10)], spacing: 10) {
                    ForEach(episodeCells, id: \.index) { cell in
                        episodeCell(cell)
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
        }
    }

    private func episodeCell(_ cell: (index: Int, vid: String)) -> some View {
        let current = progressIndex == cell.index
        return Button {
            openEpisode(cell)
        } label: {
            Text("\(cell.index)")
                .font(.system(size: 14, weight: current ? .bold : .medium))
                .foregroundColor(current ? Palette.ink : Palette.text)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(current ? Palette.cream : Palette.raised)
                )
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("episode.\(cell.index)")
    }

    private func openEpisode(_ cell: (index: Int, vid: String)) {
        Settings.setLastEpisode(cell.index, of: series.id)
        let resume: Int? = (progress?.episodeIndex == cell.index && (progress?.positionMs ?? 0) > 0)
            ? progress?.positionMs
            : nil
        app.play(detail, from: cell.index, resumeMs: resume)
        // 顺手预热这一集的播放地址（真实核心会缓存解析结果）；失败静默
        if !cell.vid.isEmpty {
            let vid = cell.vid
            let quality = UserDefaults.standard.string(forKey: Settings.qualityCap) ?? "1080p"
            Task { _ = try? await api.play(vid: vid, quality: quality, prefetch: true) }
        }
    }
}
