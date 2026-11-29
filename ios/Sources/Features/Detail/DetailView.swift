import SwiftUI

@MainActor
final class DetailModel: ObservableObject {
    let series: Series
    @Published private(set) var response: DetailResponse?
    @Published private(set) var seasons: [Season] = []
    @Published private(set) var errorMessage: String?
    @Published var introExpanded = false

    private let api: CoreAPI

    init(series: Series, api: CoreAPI) {
        self.series = series
        self.api = api
    }

    var detail: Detail? { response?.detail }

    /// 上次看到的进度（有则用于续播）
    var progress: HistoryEntry? { response?.progress }

    /// 标成"正在看"的那一集：详情给的进度优先，其次本机记的上次观看
    var currentEpisode: Int {
        if let progress, progress.episodeIndex > 0 { return progress.episodeIndex }
        return Settings.lastEpisode(of: series.id)
    }

    func load() async {
        guard response == nil else { return }
        let api = self.api
        errorMessage = nil
        do {
            let result = try await api.detail(id: series.id)
            response = result
            if result.detail.multiSeason {
                let seriesId = series.id
                Task {
                    if let list = try? await api.seasons(id: seriesId) {
                        seasons = list.items.filter { !$0.current }
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

@MainActor
struct DetailView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.horizontalSizeClass) private var sizeClass
    @StateObject private var model: DetailModel

    init(series: Series, api: CoreAPI) {
        _model = StateObject(wrappedValue: DetailModel(series: series, api: api))
    }

    private var episodeColumns: Int { sizeClass == .regular ? 10 : 5 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let detail = model.detail {
                        content(detail)
                    } else if let message = model.errorMessage {
                        ErrorRetryView(message: message) {
                            Task { await model.load() }
                        }
                    } else {
                        LoadingView(text: "正在加载详情…")
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .onAppear {
                // 上次看到很靠后的集数时，直接滚到那一集附近
                let target = model.currentEpisode
                guard target > episodeColumns else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    proxy.scrollTo("episode.\(target)", anchor: .center)
                }
            }
        }
        .background(Palette.background)
        .navigationTitle(model.series.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.load() }
        .accessibilityIdentifier("screen.detail")
    }

    private func content(_ detail: Detail) -> some View {
        Group {
            header(detail)
            actions(detail)
            introSection(detail)
            if !model.seasons.isEmpty {
                seasonsSection
            }
            episodesSection(detail)
        }
        .padding(.horizontal, Metrics.pagePadding)
    }

    // MARK: 头部

    private func header(_ detail: Detail) -> some View {
        HStack(alignment: .top, spacing: 14) {
            RemoteImage(urlString: detail.cover.isEmpty ? model.series.cover : detail.cover, preset: .large)
                .frame(width: 122, height: 122 * Metrics.posterRatio)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.32), radius: 8, x: 4, y: 6)
            VStack(alignment: .leading, spacing: 9) {
                Text(detail.title.isEmpty ? model.series.title : detail.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Palette.text)
                    .lineLimit(2)
                    .accessibilityIdentifier("text.detail.title")
                HStack(spacing: 5) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: 0xF5C451))
                    Text("全\(episodeCount(detail))集")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Palette.text)
                }
                let tags = model.series.tags
                if !tags.isEmpty {
                    Text(tags.prefix(4).joined(separator: " · "))
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                }
                if !detail.heat.isEmpty {
                    Text("\(detail.heat)热度")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSecondary)
                }
                if !detail.actors.isEmpty {
                    Text(detail.actors.joined(separator: " / "))
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    private func episodeCount(_ detail: Detail) -> Int {
        detail.count > 0 ? detail.count : detail.episodes.count
    }

    private var playTitle: String {
        guard let progress = model.progress, progress.episodeIndex > 0,
              progress.episodeIndex < episodeCount(model.detail ?? Detail(id: "", title: "", cover: "", intro: "")) else {
            return "立即播放"
        }
        return "继续播放"
    }

    // MARK: 操作

    private func actions(_ detail: Detail) -> some View {
        let favorite = app.isFavorite(detail.id) || (model.response?.favorite ?? false)
        return HStack(spacing: 12) {
            Button {
                let resume = model.progress
                app.play(detail,
                         from: resume.flatMap { $0.episodeIndex > 0 ? $0.episodeIndex : nil },
                         resumeMs: resume?.positionMs)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                    Text(playTitle)
                        .lineLimit(1)
                    if let progress = model.progress, progress.positionMs > 0 {
                        Text("\(Format.episode(progress.episodeIndex)) · \(Format.clock(Double(progress.positionMs) / 1000))")
                            .font(.system(size: 12, weight: .medium))
                            .opacity(0.72)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(Palette.ink)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .neuSelected(shape: Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("button.play")

            Button {
                Task { await app.toggleFavorite(model.series) }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: favorite ? "star.fill" : "star")
                        .font(.system(size: 17, weight: .semibold))
                    Text(favorite ? "已收藏" : "收藏")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(favorite ? Color(hex: 0xF5C451) : Palette.text)
                .frame(width: 86, height: 48)
                .neuRaised(shape: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("button.favorite")
        }
    }

    // MARK: 简介

    private func introSection(_ detail: Detail) -> some View {
        let intro = detail.intro.isEmpty ? model.series.intro : detail.intro
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "简介")
            Text(intro)
                .font(.system(size: 14))
                .lineSpacing(5)
                .foregroundColor(Palette.textSecondary)
                .lineLimit(model.introExpanded ? nil : 3)
                .accessibilityIdentifier("text.detail.intro")
            if intro.count > 60 {
                Button(model.introExpanded ? "收起" : "展开") {
                    withAnimation(.easeInOut(duration: 0.2)) { model.introExpanded.toggle() }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.text)
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 系列

    private var seasonsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "系列剧集")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.seasons) { season in
                        NavigationLink(value: Series(id: season.id, title: season.title, cover: season.cover, episodes: season.episodes)) {
                            HStack(spacing: 8) {
                                RemoteImage(urlString: season.cover)
                                    .frame(width: 34, height: 45)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(season.number > 0 ? "第 \(season.number) 季" : season.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(Palette.text)
                                        .lineLimit(1)
                                    Text("全\(season.episodes)集")
                                        .font(.system(size: 11))
                                        .foregroundColor(Palette.textTertiary)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .neuRaised(shape: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("season.\(season.id)")
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: 选集

    private func episodesSection(_ detail: Detail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let current = model.currentEpisode
            SectionHeader(title: "选集",
                          detail: current > 0 ? "正在看第 \(current) 集 · 共 \(episodeCount(detail)) 集" : "共 \(episodeCount(detail)) 集")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: episodeColumns), spacing: 10) {
                ForEach(detail.episodes) { episode in
                    Button {
                        app.play(detail, from: episode.index, resumeMs: nil)
                    } label: {
                        EpisodeTile(episode: episode, isCurrent: episode.index == model.currentEpisode)
                    }
                    .buttonStyle(PressStyle())
                    .id("episode.\(episode.index)")
                    .accessibilityIdentifier("episode.\(episode.index)")
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 6)
        }
    }
}

struct EpisodeTile: View {
    let episode: Episode
    let isCurrent: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous)
                .fill(isCurrent ? Palette.cream : Palette.raised)
                .shadow(color: .black.opacity(0.32), radius: 6, x: 3, y: 4)
                .shadow(color: .white.opacity(isCurrent ? 0 : 0.07), radius: 4, x: -2, y: -2)
            Text("\(episode.index)")
                .font(.system(size: 15, weight: isCurrent ? .bold : .semibold))
                .foregroundColor(isCurrent ? Palette.ink : Palette.text)
        }
        .frame(height: 50)
    }
}
