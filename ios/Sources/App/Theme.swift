import SwiftUI

// 视觉基调照搬 HGTV 的默认"深海蓝"材质：整站一个底色，层次全靠凸起 / 凹陷和柔光，选中态用暖白。
// 色值取自 HGTV 截图的实测采样。

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum Palette {
    /// 页面底色 #2E3138
    static let background = Color(hex: 0x2E3138)
    /// 凹陷 / 卡片底 #32373D
    static let surface = Color(hex: 0x32373D)
    /// 凸起面 #383D44
    static let raised = Color(hex: 0x383D44)
    /// 选中态的暖白 #EDE9E0
    static let cream = Color(hex: 0xEDE9E0)
    /// 暖白上的字色
    static let ink = Color(hex: 0x15161A)
    static let text = Color.white.opacity(0.93)
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.40)
    static let danger = Color(hex: 0xFF736B)
    /// 播放器里压在画面上的字，固定暖白
    static let onVideo = Color(hex: 0xF4EFE4)
}

enum Metrics {
    static let pagePadding: CGFloat = 16
    static let cardSpacing: CGFloat = 12
    static let posterRadius: CGFloat = 10
    static let tileRadius: CGFloat = 14
    /// 海报统一 3:4
    static let posterRatio: CGFloat = 4.0 / 3.0

    /// 竖屏 3 列，横屏 / 平板按宽度加列
    static func posterColumns(for width: CGFloat) -> Int {
        switch width {
        case 1100...: return 8
        case 900..<1100: return 7
        case 740..<900: return 6
        case 560..<740: return 5
        case 430..<560: return 4
        default: return 3
        }
    }

    static func shelfCardWidth(for width: CGFloat) -> CGFloat {
        width >= 700 ? 150 : width >= 430 ? 128 : 114
    }
}

// MARK: - 新拟态修饰

extension View {
    /// 凸起：同色材质 + 右下暗影 + 左上柔光。阴影画在背景层，不占布局也不裁内容。
    func neuRaised<S: Shape>(shape: S, fill: Color = Palette.raised) -> some View {
        background(
            shape
                .fill(fill)
                .shadow(color: .black.opacity(0.34), radius: 7, x: 4, y: 5)
                .shadow(color: .white.opacity(0.08), radius: 5, x: -3, y: -3)
        )
    }

    /// 选中：暖白实底
    func neuSelected<S: Shape>(shape: S) -> some View {
        background(
            shape
                .fill(Palette.cream)
                .shadow(color: .black.opacity(0.32), radius: 7, x: 4, y: 5)
        )
    }

    /// 凹陷：比底色略深，内阴影用上缘暗线模拟
    func neuInset<S: Shape>(shape: S) -> some View {
        background(
            shape
                .fill(Palette.surface)
                .overlay(shape.stroke(.black.opacity(0.25), lineWidth: 1).blur(radius: 1.5))
        )
    }

    func posterGrid<Content: View>(columns: Int, spacing: CGFloat = Metrics.cardSpacing,
                                   @ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns),
                  spacing: 18, content: content)
    }
}

extension Color {
    /// "#RRGGBB" → 颜色，解析不了返回 nil
    init?(hexString: String) {
        var text = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(hex: value)
    }
}

// MARK: - 按压反馈

extension View {
    /// 压在视频画面上的文字：深色投影，亮画面上也看得清
    func captionShadow() -> some View {
        shadow(color: .black.opacity(0.85), radius: 2, x: 0, y: 1)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 版面

struct RootBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Palette.background.ignoresSafeArea())
    }
}

extension View {
    func rootBackground() -> some View { modifier(RootBackground()) }
}

/// 顶部标题 + 右侧动作
struct SectionHeader: View {
    let title: String
    var detail: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(Palette.text)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 2) {
                        Text(actionTitle)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    }
                    .font(.system(size: 13))
                    .foregroundColor(Palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Metrics.pagePadding)
        .accessibilityElement(children: .contain)
    }
}

/// 横向滚动的胶囊行
struct ChipRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content }
                .padding(.horizontal, Metrics.pagePadding)
                .padding(.vertical, 6)
        }
    }
}

struct Chip: View {
    let label: String
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .foregroundColor(selected ? Palette.ink : Palette.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(selected ? Palette.cream : Palette.raised)
                        .shadow(color: .black.opacity(0.28), radius: 6, x: 3, y: 4)
                        .shadow(color: .white.opacity(selected ? 0 : 0.07), radius: 4, x: -2, y: -2)
                )
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("chip.\(label)")
    }
}

struct PillButton: View {
    let title: String
    var systemImage: String? = nil
    /// true = 暖白主按钮
    var prominent = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 15, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(prominent ? Palette.ink : Palette.text)
            .padding(.horizontal, 18)
            .frame(minHeight: 42)
            .background(
                Capsule()
                    .fill(prominent ? Palette.cream : Palette.raised)
                    .shadow(color: .black.opacity(0.32), radius: 7, x: 4, y: 5)
                    .shadow(color: .white.opacity(prominent ? 0 : 0.08), radius: 5, x: -3, y: -3)
            )
        }
        .buttonStyle(PressStyle())
    }
}

/// 底部细进度线
struct ProgressLine: View {
    let ratio: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28))
                Capsule()
                    .fill(Palette.cream)
                    .frame(width: max(4, proxy.size.width * min(max(ratio, 0), 1)))
            }
        }
        .frame(height: 3)
        .padding(.horizontal, 6)
        .padding(.bottom, 5)
    }
}

/// 榜单名次角标：前三名金银铜渐变
struct RankBadge: View {
    let rank: Int

    var body: some View {
        Text("\(rank)")
            .font(.system(size: 13, weight: .heavy))
            .foregroundColor(rank <= 3 ? Palette.ink : .white)
            .frame(width: 22, height: 22)
            .background(Circle().fill(style))
            .shadow(color: .black.opacity(0.45), radius: 3, x: 1, y: 2)
            .padding(5)
    }

    private var style: AnyShapeStyle {
        switch rank {
        case 1:
            return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFBE39C), Color(hex: 0xD4952F)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        case 2:
            return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xF0F3F7), Color(hex: 0xA7AFBB)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        case 3:
            return AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xF0BE8E), Color(hex: 0xB56E37)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
        default:
            return AnyShapeStyle(Color.black.opacity(0.5))
        }
    }
}

// MARK: - 状态视图

struct LoadingView: View {
    var text: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(Palette.cream)
                .scaleEffect(1.15)
            if let text {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundColor(Palette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .accessibilityIdentifier("view.loading")
    }
}

struct ErrorRetryView: View {
    let message: String
    var retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34, weight: .regular))
                .foregroundColor(Palette.textTertiary)
            Text(message)
                .font(.system(size: 14))
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(6)
                .padding(.horizontal, 32)
                .accessibilityIdentifier("text.error")
            Button(action: retry) {
                Text("重试")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.ink)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 10)
                    .background(
                        Capsule().fill(Palette.cream)
                            .shadow(color: .black.opacity(0.32), radius: 6, x: 3, y: 4)
                    )
            }
            .buttonStyle(PressStyle())
            .accessibilityIdentifier("button.retry")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

struct EmptyHint: View {
    let text: String
    var systemImage: String = "tray"

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundColor(Palette.textTertiary)
            Text(text)
                .font(.system(size: 14))
                .foregroundColor(Palette.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .accessibilityIdentifier("view.empty")
    }
}

/// 轻提示：压在底部导航上方的一条胶囊
struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(Palette.text)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Capsule().fill(Color(hex: 0x1F2126)).shadow(color: .black.opacity(0.4), radius: 10, x: 0, y: 4))
            .padding(.bottom, 72)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .accessibilityIdentifier("text.toast")
            .allowsHitTesting(false)
    }
}

// MARK: - 海报卡

struct SeriesCard: View {
    let series: Series
    /// 剧架里给定宽度；网格里传 nil 让卡片撑满列宽
    var width: CGFloat? = nil
    var progress: Double? = nil
    var showsRank = false
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            poster
            Text(series.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.text)
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
    }

    private var poster: some View {
        Group {
            if let width {
                RemoteImage(urlString: series.cover)
                    .frame(width: width, height: width * Metrics.posterRatio)
            } else {
                RemoteImage(urlString: series.cover)
                    .aspectRatio(1 / Metrics.posterRatio, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Metrics.posterRadius, style: .continuous))
        .overlay(alignment: .topLeading) {
            if showsRank, series.rank > 0 { RankBadge(rank: series.rank) }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                Text(badgeText)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.9), radius: 2, x: 0, y: 1)
                    .padding(.bottom, progress == nil ? 6 : 2)
                if let progress {
                    ProgressLine(ratio: progress)
                }
            }
        }
        .shadow(color: .black.opacity(0.28), radius: 6, x: 3, y: 5)
    }

    private var badgeText: String {
        if series.episodes > 0 { return "全\(series.episodes)集" }
        let plays = Format.plays(series.plays)
        return plays.isEmpty ? "" : "\(plays)播放"
    }
}

/// 横向剧架：标题 + 一排海报
struct Shelf: View {
    let title: String
    var items: [Series]
    var showsRank = false
    var cardWidth: CGFloat = 114
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title, actionTitle: actionTitle, action: action)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Metrics.cardSpacing) {
                    ForEach(items) { series in
                        NavigationLink(value: series) {
                            SeriesCard(series: series, width: cardWidth, showsRank: showsRank)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityIdentifier("card.\(series.id)")
                    }
                }
                .padding(.horizontal, Metrics.pagePadding)
            }
            .accessibilityIdentifier("shelf.\(title)")
        }
    }
}
