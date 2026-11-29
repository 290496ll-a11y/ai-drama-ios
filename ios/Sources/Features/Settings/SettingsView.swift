import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var app: AppState

    @AppStorage(Settings.speed) private var defaultSpeed = 1.0
    @AppStorage(Settings.qualityCap) private var qualityCap = "720p"
    @AppStorage(Settings.autoNext) private var autoNext = true
    @AppStorage(Settings.danmakuEnabled) private var danmakuEnabled = true
    @AppStorage(Settings.danmakuArea) private var danmakuArea = "top"
    @AppStorage(Settings.danmakuOpacity) private var danmakuOpacity = 0.9
    @AppStorage(Settings.danmakuSize) private var danmakuSize = 17.0

    init(api: CoreAPI) {}

    // body 拆成几块独立的视图：整个塞在一个表达式里编译器类型检查会超时
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                playbackGroup
                dataGroup
                aboutGroup
            }
            .padding(16)
            .padding(.bottom, 24)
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
            speedRow
            qualityRow
            toggleRow("自动连播", detail: "一集播完自动接下一集", isOn: $autoNext)
            toggleRow("显示弹幕", detail: "未登录时平台下发的弹幕很少", isOn: $danmakuEnabled)
            areaRow
            settingRow("弹幕透明度") { slider($danmakuOpacity, range: 0.2...1) }
            settingRow("弹幕字号") { slider($danmakuSize, range: 14...26, step: 1) }
        }
    }

    private var speedRow: some View {
        settingRow("默认倍速") {
            ChipRow {
                ForEach(Settings.speeds, id: \.self) { value in
                    Chip(label: "\(Settings.formatSpeed(value))×", selected: abs(defaultSpeed - value) < 0.001) {
                        defaultSpeed = value
                    }
                }
            }
        }
    }

    private var qualityRow: some View {
        settingRow("清晰度上限") {
            ChipRow {
                ForEach(Settings.qualities, id: \.self) { quality in
                    Chip(label: quality.uppercased(), selected: qualityCap == quality) {
                        qualityCap = quality
                    }
                }
            }
        }
    }

    private var areaRow: some View {
        settingRow("弹幕显示区域") {
            ChipRow {
                ForEach(PlayerModel.DanmakuArea.allCases, id: \.rawValue) { area in
                    Chip(label: area.label, selected: danmakuArea == area.rawValue) {
                        danmakuArea = area.rawValue
                    }
                }
            }
        }
    }

    // MARK: 数据

    private var dataGroup: some View {
        group("数据") {
            actionRow("清空搜索历史", icon: "clock.arrow.circlepath") {
                Settings.clearSearchHistory()
                app.showToast("已清空搜索历史")
            }
            actionRow("清空缓存", icon: "photo.on.rectangle") {
                ImagePipeline.clearCache()
                ResponseCache.shared.removeAll()
                app.showToast("已清空缓存")
            }
        }
    }

    // MARK: 关于

    private var aboutGroup: some View {
        group("关于") {
            valueRow("核心版本", value: coreVersionText)
            diagnosticsRow
            valueRow("界面", value: "参照 HGTV 自绘")
            licenseRow
        }
    }

    private var coreVersionText: String {
        if let core = app.coreInfo { return "v\(core.version)" }
        return app.isFixture ? "内置样本" : "未就绪"
    }

    private var diagnosticsRow: some View {
        NavigationLink(value: AppRoute.diagnostics) {
            HStack(spacing: 12) {
                Image(systemName: "stethoscope")
                    .font(.system(size: 17))
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 24)
                Text("运行诊断")
                    .font(.system(size: 15))
                    .foregroundColor(Palette.text)
                Spacer()
                chevron
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("button.diagnostics")
    }

    private var licenseRow: some View {
        Link(destination: URL(string: "https://github.com/290496ll-a11y/ai-drama-ios")!) {
            HStack {
                Text("开源许可（GPL-3.0）")
                    .font(.system(size: 15))
                    .foregroundColor(Palette.text)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Palette.textTertiary)
    }

    // MARK: 版面

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
                .padding(.leading, 8)
            VStack(spacing: 0) {
                content()
            }
            .neuInset(shape: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func settingRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(Palette.text)
                .padding(.horizontal, 16)
                .padding(.top, 14)
            content()
                .padding(.bottom, 8)
        }
    }

    private func slider(_ value: Binding<Double>, range: ClosedRange<Double>, step: Double = 0.05) -> some View {
        Slider(value: value, in: range, step: step)
            .tint(Palette.cream)
            .padding(.horizontal, 16)
    }

    private func toggleRow(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(Palette.text)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Palette.cream)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(Palette.text)
                Spacer()
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func valueRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15))
                .foregroundColor(Palette.text)
            Spacer()
            Text(value)
                .font(.system(size: 14))
                .foregroundColor(Palette.textSecondary)
        }
        .padding(16)
    }
}
