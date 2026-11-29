import SwiftUI

// 设置页：倍速 / 清晰度上限 / 自动连播 / 弹幕，全部读写 Support.swift 里 Settings 定义的
// UserDefaults 键，和 PlayerView 共用同一份偏好。
// 诊断入口用 NavigationLink(value: AppRoute.diagnostics)，destination 由外层 TabRoot 注册。

struct SettingsView: View {
    let api: CoreAPI

    @EnvironmentObject var app: AppState

    // 键名全部来自 Settings 枚举；默认值与 PlayerView 读取时的兜底保持一致
    @AppStorage(Settings.speed) private var speed: Double = 1.0
    @AppStorage(Settings.qualityCap) private var qualityCap = "1080p"
    @AppStorage(Settings.autoNext) private var autoNext = true
    @AppStorage(Settings.danmakuEnabled) private var danmakuOn = true
    @AppStorage(Settings.danmakuArea) private var danmakuArea = 0.5
    @AppStorage(Settings.danmakuOpacity) private var danmakuOpacity = 0.85
    @AppStorage(Settings.danmakuSize) private var danmakuSize = 1.0

    @State private var searchHistoryCount = Settings.searchHistoryList.count

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                playbackGroup
                danmakuGroup
                dataGroup
                aboutGroup
                Text("以上偏好只保存在本机，不会同步到云端。")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
            }
            .padding(.vertical, 14)
        }
        .background(Palette.background)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .accessibilityIdentifier("screen.settings")
    }

    // MARK: 播放

    private var playbackGroup: some View {
        group("播放") {
            row {
                VStack(alignment: .leading, spacing: 10) {
                    rowLabel("默认倍速", detail: Settings.formatSpeed(speed) + "×")
                    optionGrid(Settings.speeds.map { Settings.formatSpeed($0) + "×" },
                               selectedIndex: Settings.speeds.firstIndex { abs($0 - speed) < 0.001 }) { index in
                        speed = Settings.speeds[index]
                    }
                }
            }
            divider()
            row {
                VStack(alignment: .leading, spacing: 10) {
                    rowLabel("清晰度上限", detail: qualityCap)
                    optionGrid(Settings.qualities,
                               selectedIndex: Settings.qualities.firstIndex(of: qualityCap)) { index in
                        qualityCap = Settings.qualities[index]
                    }
                    Text("点播时优先请求不高于上限的档位；片源没有对应档位时由核心就近选择。")
                        .font(.system(size: 11))
                        .foregroundColor(Palette.textTertiary)
                }
            }
            divider()
            row {
                toggleRow("自动连播", detail: "一集播完自动播下一集", binding: $autoNext)
            }
        }
    }

    // MARK: 弹幕

    private var danmakuGroup: some View {
        group("弹幕") {
            row {
                toggleRow("弹幕", detail: nil, binding: $danmakuOn)
            }
            if danmakuOn {
                divider()
                row {
                    sliderRow("显示区域", value: $danmakuArea, range: 0.25...1, step: 0.25) { value in
                        "\(Int(value * 100))%"
                    }
                }
                divider()
                row {
                    sliderRow("不透明度", value: $danmakuOpacity, range: 0.3...1, step: 0.05) { value in
                        "\(Int(value * 100))%"
                    }
                }
                divider()
                row {
                    sliderRow("字号", value: $danmakuSize, range: 0.8...1.6, step: 0.1) { value in
                        String(format: "%.1f×", value)
                    }
                }
            }
        }
    }

    // MARK: 数据

    private var dataGroup: some View {
        group("数据") {
            row {
                Button {
                    Settings.clearSearchHistory()
                    searchHistoryCount = Settings.searchHistoryList.count
                    app.showToast("已清除搜索历史")
                } label: {
                    HStack {
                        rowLabel("清除搜索历史", detail: searchHistoryCount == 0 ? "暂无记录" : "\(searchHistoryCount) 条")
                        Spacer()
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundColor(Palette.textTertiary)
                    }
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.clearSearchHistory")
            }
        }
    }

    // MARK: 关于

    private var aboutGroup: some View {
        group("关于") {
            row {
                NavigationLink(value: AppRoute.diagnostics) {
                    HStack {
                        rowLabel("诊断信息", detail: "core.info / 自检报告")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.textTertiary)
                    }
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("link.diagnostics")
            }
            divider()
            row {
                rowLabel("核心版本", detail: app.coreInfo.map { "v\($0.version)" } ?? "尚未启动")
            }
            divider()
            row {
                rowLabel("运行模式", detail: app.isFixture ? "样本模式（不联网）" : "真实核心")
            }
        }
    }

    // MARK: 容器与行

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .neuInset(shape: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
            .padding(.horizontal, Metrics.pagePadding)
        }
    }

    private func row<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func divider() -> some View {
        Divider().overlay(Color.white.opacity(0.07))
    }

    private func rowLabel(_ title: String, detail: String? = nil) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(Palette.text)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    private func toggleRow(_ title: String, detail: String?, binding: Binding<Bool>) -> some View {
        HStack {
            rowLabel(title, detail: detail)
            Spacer()
            Toggle("", isOn: binding)
                .labelsHidden()
                .tint(Palette.cream)
                .frame(width: 52)
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           step: Double?, display: (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                rowLabel(title)
                Spacer()
                Text(display(value.wrappedValue))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(Palette.textSecondary)
            }
            Group {
                if let step {
                    Slider(value: value, in: range, step: step)
                } else {
                    Slider(value: value, in: range)
                }
            }
            .tint(Palette.cream)
        }
    }

    private func optionGrid(_ labels: [String], selectedIndex: Int?, action: @escaping (Int) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(labels.indices, id: \.self) { index in
                Button {
                    action(index)
                } label: {
                    Text(labels[index])
                        .font(.system(size: 13, weight: index == selectedIndex ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundColor(index == selectedIndex ? Palette.ink : Palette.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(Capsule().fill(index == selectedIndex ? Palette.cream : Palette.raised))
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}
