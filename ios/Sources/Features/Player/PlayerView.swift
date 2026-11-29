import AVFoundation
import SwiftUI

/// AVPlayerLayer 的壳：画面永远等比完整显示，多余处留黑边
struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerHostView {
        let view = PlayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerHostView, context: Context) {
        if view.playerLayer.player !== player {
            view.playerLayer.player = player
        }
    }
}

final class PlayerHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 未实现")
    }
}

// MARK: - 播放页

@MainActor
struct PlayerView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: PlayerModel
    /// 上下滑时手指的位移，用来做"松开换集"的提示
    @State private var swipeOffset: CGFloat = 0

    init(request: PlaybackRequest, api: CoreAPI) {
        _model = StateObject(wrappedValue: PlayerModel(request: request, api: api))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { proxy in
                ZStack {
                    VideoSurface(player: model.player)
                    let video = videoRect(in: proxy.size)
                    DanmakuOverlay(model: model, frame: video)
                    stageOverlay(in: video)
                    swipeHint
                }
                .contentShape(Rectangle())
            }
            .ignoresSafeArea()
            controls
        }
        .onTapGesture(count: 2) { model.togglePlay() }
        .onTapGesture { toggleControls() }
        .simultaneousGesture(swipeGesture)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task {
            model.mediaBaseUrl = app.coreInfo?.mediaBaseUrl ?? ""
            app.prepareAudioSession()
            UIApplication.shared.isIdleTimerDisabled = true
            await model.start()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            model.stop()
            Task { await app.refreshAccount() }
        }
        .sheet(isPresented: $model.settingsVisible) {
            PlayerSettingsSheet(model: model)
                .presentationDetents([.medium, .large])
        }
        .accessibilityIdentifier("screen.player")
    }

    /// 短剧基本都是竖屏 9:16，横屏时上下留黑边；以实际分辨率为准做等比适配
    private func videoRect(in size: CGSize) -> CGRect {
        let aspect = model.videoSize == .zero ? 9.0 / 16.0 : model.videoSize.width / model.videoSize.height
        guard size.width > 0, size.height > 0, aspect > 0 else { return .zero }
        var width = size.width
        var height = width / aspect
        if height > size.height {
            height = size.height
            width = height * aspect
        }
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    private func toggleControls() {
        if model.controlsVisible {
            withAnimation(.easeOut(duration: 0.18)) { model.controlsVisible = false }
        } else {
            model.showControls()
        }
    }

    // MARK: 手势

    /// 上下滑换集：竖向位移明显大于横向、且起点不在屏幕顶部（避开系统的下拉退出手势）
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .local)
            .onChanged { value in
                let vertical = abs(value.translation.height) > abs(value.translation.width) * 1.2
                swipeOffset = (vertical && value.startLocation.y > 90) ? value.translation.height : 0
            }
            .onEnded { value in
                defer { swipeOffset = 0 }
                let vertical = abs(value.translation.height) > abs(value.translation.width) * 1.2
                guard vertical, value.startLocation.y > 90, abs(value.translation.height) > 110 else { return }
                model.swipeSwitch(direction: value.translation.height < 0 ? 1 : -1)
            }
    }

    @ViewBuilder
    private var swipeHint: some View {
        if swipeOffset != 0, swipeOffset < 0 ? model.hasNext : model.hasPrevious {
            VStack(spacing: 6) {
                Image(systemName: swipeOffset < 0 ? "chevron.up" : "chevron.down")
                    .font(.system(size: 26, weight: .bold))
                Text(swipeOffset < 0 ? "松开看下一集" : "松开看上一集")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundColor(Palette.ink)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Capsule().fill(Palette.cream))
            .opacity(min(1, Double(abs(swipeOffset)) / 90))
            .offset(y: swipeOffset * 0.25)
            .allowsHitTesting(false)
            .accessibilityIdentifier("view.swipeHint")
        }
    }

    // MARK: 阶段遮罩

    @ViewBuilder
    private func stageOverlay(in video: CGRect) -> some View {
        switch model.phase {
        case .preparing, .buffering:
            let side = min(video.width, 210)
            VStack(spacing: 14) {
                RemoteImage(urlString: model.currentEpisode?.cover ?? model.detail?.cover ?? "")
                    .frame(width: side, height: side * Metrics.posterRatio)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .opacity(0.85)
                ProgressView()
                    .tint(Palette.onVideo)
                Text("第 \(model.index + 1) 集")
                    .font(.system(size: 13))
                    .foregroundColor(Palette.onVideo.opacity(0.8))
            }
            .frame(width: video.width, height: video.height)
            .background(Color.black.opacity(0.55))
            .position(x: video.midX, y: video.midY)
            .accessibilityIdentifier("view.playerLoading")
        case .failed(let message):
            VStack(spacing: 16) {
                Image(systemName: "play.slash")
                    .font(.system(size: 34))
                    .foregroundColor(Palette.onVideo.opacity(0.7))
                Text("这一集播放失败")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.onVideo)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundColor(Palette.onVideo.opacity(0.65))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .padding(.horizontal, 36)
                    .accessibilityIdentifier("text.playerError")
                HStack(spacing: 12) {
                    stageButton("重试", prominent: true) { model.retry() }
                    if model.hasNext {
                        stageButton("下一集") { model.playNext() }
                    }
                }
            }
            .padding(.vertical, 28)
            .frame(width: video.width, height: video.height)
            .background(Color.black.opacity(0.72))
            .position(x: video.midX, y: video.midY)
            .accessibilityIdentifier("view.playerFailed")
        case .ended:
            VStack(spacing: 16) {
                Text("本集已播完")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.onVideo)
                    .captionShadow()
                HStack(spacing: 12) {
                    stageButton("重新播放") { model.togglePlay() }
                    if model.hasNext {
                        stageButton("播放下一集", prominent: true) { model.playNext() }
                    }
                }
            }
            .padding(.vertical, 28)
            .frame(width: video.width, height: video.height)
            .background(Color.black.opacity(0.55))
            .position(x: video.midX, y: video.midY)
            .accessibilityIdentifier("view.playerEnded")
        case .playing, .paused:
            EmptyView()
        }
    }

    private func stageButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(prominent ? Palette.ink : Palette.onVideo)
                .padding(.horizontal, 24)
                .frame(height: 42)
                .background(
                    Capsule()
                        .fill(prominent ? Palette.cream : Color.white.opacity(0.16))
                )
        }
        .buttonStyle(PressStyle())
        .accessibilityIdentifier("button.\(title)")
    }

    // MARK: 控件

    private var controls: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .opacity(model.controlsVisible ? 1 : 0)
        .allowsHitTesting(model.controlsVisible)
        .accessibilityHidden(!model.controlsVisible)
        .animation(.easeInOut(duration: 0.18), value: model.controlsVisible)
        .accessibilityIdentifier("view.controls")
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(Palette.onVideo)
                    .captionShadow()
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("button.closePlayer")
            VStack(alignment: .leading, spacing: 3) {
                Text(model.detail?.title ?? model.request.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Palette.onVideo)
                    .captionShadow()
                    .lineLimit(1)
                Text("第 \(model.index + 1) 集 · 共 \(model.episodeCount) 集\(model.definition.isEmpty ? "" : " · \(model.definition.uppercased())")")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.onVideo.opacity(0.78))
                    .captionShadow()
                    .lineLimit(1)
                    .accessibilityIdentifier("text.playerEpisode")
            }
            Spacer(minLength: 0)
            Button {
                model.settingsVisible = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(Palette.onVideo)
                    .captionShadow()
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("button.playerSettings")
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
            SeekBar(model: model)
            HStack {
                Text(Format.clock(model.currentTime))
                    .monospacedDigit()
                Spacer()
                Text(model.duration > 0 ? Format.clock(model.duration) : "")
                    .monospacedDigit()
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(Palette.onVideo)
            .captionShadow()
            .padding(.horizontal, 14)
            HStack(spacing: 0) {
                controlButton("弹幕", icon: model.danmakuEnabled ? "text.bubble.fill" : "text.bubble.slash",
                              dimmed: !model.danmakuEnabled) {
                    model.setDanmakuEnabled(!model.danmakuEnabled)
                }
                .accessibilityIdentifier("button.danmaku")
                controlButton("上一集", icon: "backward.end", dimmed: !model.hasPrevious) {
                    model.playPrevious()
                }
                .accessibilityIdentifier("button.previous")
                Button {
                    model.togglePlay()
                } label: {
                    Image(systemName: model.phase == .paused || model.phase == .ended ? "play.fill" : "pause.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(Palette.ink)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(Palette.cream))
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.playPause")
                controlButton("下一集", icon: "forward.end", dimmed: !model.hasNext) {
                    model.playNext()
                }
                .accessibilityIdentifier("button.next")
                controlButton("设置", icon: "slider.horizontal.3") {
                    model.settingsVisible = true
                }
                .accessibilityIdentifier("button.settings")
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func controlButton(_ title: String, icon: String, dimmed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundColor(Palette.onVideo)
            .captionShadow()
            .opacity(dimmed ? 0.38 : 1)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

// MARK: - 进度条

struct SeekBar: View {
    @ObservedObject var model: PlayerModel
    @State private var scrub: Double?

    private var value: Double { scrub ?? model.currentTime }
    private var ratio: Double { model.duration > 0 ? min(max(value / model.duration, 0), 1) : 0 }
    private var bufferedRatio: Double { model.duration > 0 ? min(max(model.buffered / model.duration, 0), 1) : 0 }

    var body: some View {
        let knobSize: CGFloat = scrub == nil ? 13 : 17
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28)).frame(height: 4)
                Capsule().fill(Color.white.opacity(0.5)).frame(width: width * bufferedRatio, height: 4)
                Capsule().fill(Palette.onVideo).frame(width: width * ratio, height: 4)
                Circle()
                    .fill(Palette.onVideo)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .offset(x: width * ratio - knobSize / 2)
                if let scrub {
                    Text(Format.clock(scrub))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(Palette.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.cream))
                        .offset(x: min(max(width * ratio - 24, 0), width - 48), y: -30)
                        .accessibilityIdentifier("text.scrubTime")
                }
            }
            .frame(height: 32)
            .contentShape(Rectangle())
            .gesture(drag(in: width))
        }
        .frame(height: 32)
        .accessibilityIdentifier("seekbar")
    }

    private func drag(in width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                model.scrubbing = true
                let unit = min(max(value.location.x / width, 0), 1)
                scrub = unit * model.duration
            }
            .onEnded { value in
                let unit = min(max(value.location.x / width, 0), 1)
                model.seek(to: unit * model.duration)
                scrub = nil
                model.scrubbing = false
                model.scheduleControlsHide()
            }
    }
}

// MARK: - 播放设置

struct PlayerSettingsSheet: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("播放设置")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Palette.text)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                row("倍速") {
                    ChipRow {
                        ForEach(Settings.speeds, id: \.self) { value in
                            Chip(label: "\(Settings.formatSpeed(value))×", selected: abs(model.speed - value) < 0.001) {
                                model.setSpeed(value)
                            }
                        }
                    }
                }

                row("清晰度") {
                    ChipRow {
                        let options = model.gears.isEmpty ? Settings.qualities : model.gears.map(\.definition)
                        ForEach(options, id: \.self) { quality in
                            Chip(label: quality.uppercased(), selected: quality == model.qualityCap) {
                                model.setQuality(quality)
                            }
                        }
                    }
                }

                row("弹幕") {
                    ChipRow {
                        Chip(label: "开启", selected: model.danmakuEnabled) { model.setDanmakuEnabled(true) }
                        Chip(label: "关闭", selected: !model.danmakuEnabled) { model.setDanmakuEnabled(false) }
                        ForEach(PlayerModel.DanmakuArea.allCases, id: \.rawValue) { area in
                            Chip(label: area.label, selected: model.danmakuArea == area) {
                                model.setDanmakuArea(area)
                            }
                        }
                    }
                }

                if model.danmakuEnabled, model.danmakuArea != .hidden {
                    row("弹幕透明度") {
                        Slider(value: Binding(get: { model.danmakuOpacity }, set: { model.setDanmakuOpacity($0) }), in: 0.2...1)
                            .tint(Palette.cream)
                    }
                    row("弹幕字号") {
                        HStack(spacing: 12) {
                            Text("小").font(.system(size: 12)).foregroundColor(Palette.textTertiary)
                            Slider(value: Binding(get: { model.danmakuFontSize }, set: { model.setDanmakuFontSize($0) }),
                                   in: 14...26, step: 1)
                                .tint(Palette.cream)
                            Text("大").font(.system(size: 14)).foregroundColor(Palette.textTertiary)
                        }
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自动连播")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(Palette.text)
                        Text("一集播完自动接下一集")
                            .font(.system(size: 12))
                            .foregroundColor(Palette.textTertiary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { model.autoNext }, set: { model.setAutoNext($0) }))
                        .labelsHidden()
                        .tint(Palette.cream)
                        .accessibilityIdentifier("toggle.autoNext")
                }
                .padding(.vertical, 6)
                Spacer(minLength: 20)
            }
            .padding(20)
        }
        .background(Palette.background)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("sheet.playerSettings")
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.textSecondary)
                .padding(.leading, 4)
            content()
        }
    }
}
