import SwiftUI

// MARK: - 文案处理

/// 弹幕里的表情标签（[笑哭] 这种）换成系统表情；标签名取自红果评论的表情表
enum DanmakuText {
    private static let emoji: [String: String] = [
        "微笑": "🙂", "偷笑": "🤭", "笑": "😄", "什么": "❓", "害羞": "😳", "爱慕": "😍", "飞吻": "😘",
        "奸笑": "😏", "尬笑": "😅", "思考": "🤔", "撇嘴": "🙁", "做鬼脸": "😜", "酷": "😎", "翻白眼": "🙄",
        "惊呆": "😲", "震惊": "😱", "送心": "❤️", "委屈": "🥺", "快哭了": "😢", "笑哭": "😂", "哭": "😭",
        "大笑": "😆", "舔屏": "😋", "怒": "😡", "捂脸": "🤦", "吐": "🤮", "恐惧": "😨", "抓狂": "😫",
        "敬礼": "🫡", "石化": "🗿", "OK": "👌", "赞": "👍", "爱心": "💗", "伤心": "💔", "KISS": "💋",
        "懂了": "💡", "探究": "🔍", "重拳出击": "👊", "吃瓜": "🍉", "盯": "👀", "你细品": "🍵",
        "赶稿中": "✍️", "注意": "⚠️", "饱了": "🤤", "码住": "📌", "学会了": "📝", "顶帖": "⬆️",
        "求爆更": "⏰", "求关注": "🔔", "爽": "🥳", "鼓掌": "👏", "没看够": "👀", "送花": "🌹",
    ]

    static func display(_ raw: String) -> String {
        guard raw.contains("["), raw.contains("]") else { return raw }
        var text = raw
        for (tag, symbol) in emoji {
            text = text.replacingOccurrences(of: "[\(tag)]", with: symbol)
        }
        return text
    }

    /// 估算文字宽度：中文按一个字宽，ASCII 约半个，表情按 1.15 个
    static func estimatedWidth(_ text: String, fontSize: CGFloat) -> CGFloat {
        var units: CGFloat = 0
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                units += 0.56
            } else if scalar.value == 0xFE0F || (0x1F3FB...0x1F3FF).contains(scalar.value) {
                continue
            } else if scalar.properties.isEmoji {
                units += 1.15
            } else {
                units += 1
            }
        }
        return units * fontSize + 14
    }
}

// MARK: - 轨道排布

/// 一集弹幕的静态排布：每条归到哪条轨道、什么时候出现、飞多快。
/// 排一次就够，逐帧渲染时只做位置计算。
struct DanmakuLayout {
    struct Line: Identifiable {
        let id: String
        let text: String
        let color: Color
        let lane: Int
        let width: CGFloat
        /// 出现的时刻（秒）
        let start: Double
        /// 从进入到完全飞出画面经过的秒数
        let travel: Double
    }

    let lines: [Line]
    /// 横向速度（pt/s）
    let speed: Double
    let laneHeight: CGFloat

    static func build(_ items: [DanmakuItem], viewWidth: CGFloat, fontSize: CGFloat, maxLanes requestedLanes: Int) -> DanmakuLayout {
        let maxLanes = max(1, requestedLanes)
        let speed = Double(max(60, viewWidth / 6.5))
        var laneFree: [Double] = []
        var lines: [Line] = []
        for item in items.sorted(by: { $0.offsetMs < $1.offsetMs }) {
            guard item.mode == "scroll", item.offsetMs >= 0 else { continue }
            let text = DanmakuText.display(item.text)
            guard !text.isEmpty else { continue }
            let width = DanmakuText.estimatedWidth(text, fontSize: fontSize)
            let start = Double(item.offsetMs) / 1000
            var lane = 0
            while lane < laneFree.count, laneFree[lane] > start { lane += 1 }
            if lane >= maxLanes {
                // 轨道全占着：挑最早空出来的那条，宁可叠一下也不丢
                lane = (0..<laneFree.count).min { laneFree[$0] < laneFree[$1] } ?? 0
            } else if lane == laneFree.count {
                laneFree.append(0)
            }
            laneFree[lane] = start + Double(width + 28) / speed
            lines.append(Line(id: item.id,
                              text: text,
                              color: Color(hexString: item.color) ?? Palette.onVideo,
                              lane: lane,
                              width: width,
                              start: start,
                              travel: Double((viewWidth + width) / CGFloat(speed))))
        }
        return DanmakuLayout(lines: lines, speed: speed, laneHeight: fontSize + 10)
    }
}

// MARK: - 渲染

/// 弹幕层：贴着视频画面区域，按播放进度逐帧计算每条的横向位置
struct DanmakuOverlay: View {
    @ObservedObject var model: PlayerModel
    /// 视频画面在整个屏幕坐标里的位置
    let frame: CGRect
    /// 给顶部标题栏留出的高度
    private let topInset: CGFloat = 58

    @State private var layout: DanmakuLayout?

    private var maxLanes: Int {
        switch model.danmakuArea {
        case .top: return 4
        case .full: return max(1, Int((frame.height - topInset - 150) / (model.danmakuFontSize + 10)))
        case .hidden: return 0
        }
    }

    /// 这些因素任一变化都要重排
    private var layoutKey: String {
        "\(model.danmaku.count)-\(model.danmaku.first?.id ?? "")-\(Int(frame.width))-\(Int(frame.height))-\(model.danmakuArea.rawValue)-\(Int(model.danmakuFontSize))"
    }

    var body: some View {
        if model.danmakuEnabled, model.danmakuArea != .hidden, !model.danmaku.isEmpty, frame.width > 0 {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0,
                                    paused: model.phase == .paused || model.phase == .ended || model.phase == .preparing)) { _ in
                canvas
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .clipped()
            .allowsHitTesting(false)
            .task(id: layoutKey) {
                layout = DanmakuLayout.build(model.danmaku, viewWidth: frame.width,
                                             fontSize: model.danmakuFontSize, maxLanes: maxLanes)
            }
        }
    }

    private var canvas: some View {
        let current = layout
        let raw = model.player.currentTime().seconds
        let time = raw.isFinite ? raw : 0
        let fontSize = model.danmakuFontSize
        return ZStack(alignment: .topLeading) {
            ForEach(current?.lines ?? []) { line in
                let age = time - line.start
                if age >= 0, age <= line.travel, let speed = current?.speed, let laneHeight = current?.laneHeight {
                    Text(line.text)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundColor(line.color)
                        .shadow(color: .black.opacity(0.85), radius: 1.5, x: 0, y: 1)
                        .lineLimit(1)
                        .fixedSize()
                        .position(x: frame.width - age * speed - line.width / 2,
                                  y: topInset + CGFloat(line.lane) * laneHeight + laneHeight / 2)
                }
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .opacity(model.danmakuOpacity)
    }
}
