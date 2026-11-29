import ImageIO
import SwiftUI
import UIKit

// MARK: - 格式化

enum Format {
    /// 秒 → mm:ss 或 h:mm:ss
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// 播放量 → 8518980 变成 "851.9万"
    static func plays(_ count: Int) -> String {
        guard count > 0 else { return "" }
        if count >= 100_000_000 {
            return compact(Double(count) / 100_000_000) + "亿"
        }
        if count >= 10_000 {
            return compact(Double(count) / 10_000) + "万"
        }
        return String(count)
    }

    private static func compact(_ value: Double) -> String {
        if value >= 100 { return String(Int(value.rounded())) }
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    static func episode(_ index: Int) -> String { "第 \(index) 集" }
}

// MARK: - 封面缩略图
// 原图 1400×2000、每张 400KB 起；字节的图片服务支持 ~tplv-shrink:短边:0 直接出缩略图，360 档只有 54KB。

enum CoverURL {
    enum Preset: Int {
        /// 列表 / 剧架里的海报
        case small = 360
        /// 详情页大图
        case large = 720
    }

    static func thumbnail(_ raw: String?, preset: Preset = .small) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        guard let marker = raw.range(of: "~tplv-") else { return URL(string: raw) }
        let head = raw[..<marker.lowerBound]
        let tail = raw[marker.lowerBound...]
        let query: String
        if let mark = tail.firstIndex(of: "?") {
            query = String(tail[mark...])
        } else {
            query = ""
        }
        return URL(string: "\(head)~tplv-shrink:\(preset.rawValue):0.jpeg\(query)")
    }
}

// MARK: - 图片加载

/// 图片网络会话和内存缓存放在非隔离的命名空间里，任何线程都能取
enum ImagePipeline {
    static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        let cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ImageCache", isDirectory: true)
        configuration.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024,
                                          diskCapacity: 320 * 1024 * 1024,
                                          directory: cacheDirectory)
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
        ]
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    static func clearCache() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image, scale: 1, orientation: .up)
    }
}

@MainActor
final class ImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var failed = false

    private var task: Task<Void, Never>?
    private var currentKey = ""

    func load(_ urlString: String?, preset: CoverURL.Preset = .small, maxPixel: CGFloat = 900) {
        guard let url = CoverURL.thumbnail(urlString, preset: preset) else {
            task?.cancel()
            image = nil
            failed = true
            return
        }
        let key = url.absoluteString
        if key == currentKey { return }
        currentKey = key
        task?.cancel()
        failed = false

        if let hit = ImagePipeline.memory.object(forKey: key as NSString) {
            image = hit
            return
        }
        image = nil
        task = Task { [weak self] in
            do {
                let (data, _) = try await ImagePipeline.session.data(from: url)
                guard let decoded = ImagePipeline.decode(data, maxPixel: maxPixel) else {
                    throw URLError(.cannotDecodeContentData)
                }
                guard !Task.isCancelled, let self else { return }
                let cost = Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4)
                ImagePipeline.memory.setObject(decoded, forKey: key as NSString, cost: cost)
                self.image = decoded
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.failed = true
            }
        }
    }
}

/// 预热接下来要用的封面（播放器换集时不想看到空白）
enum ImagePrefetcher {
    private static let queue = OperationQueue()
    private static var warmed = Set<String>()

    static func warm(_ urlStrings: [String]) {
        for raw in urlStrings {
            guard let url = CoverURL.thumbnail(raw) else { continue }
            let key = url.absoluteString
            guard !warmed.contains(key) else { continue }
            warmed.insert(key)
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            ImagePipeline.session.dataTask(with: request) { _, _, _ in }.resume()
        }
    }
}

@MainActor
struct RemoteImage: View {
    let urlString: String?
    var preset: CoverURL.Preset = .small

    @StateObject private var loader = ImageLoader()

    var body: some View {
        ZStack {
            Palette.surface
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if loader.failed {
                Image(systemName: "photo")
                    .font(.system(size: 22))
                    .foregroundColor(Palette.textTertiary)
            } else {
                ProgressView()
                    .tint(Palette.textTertiary)
                    .scaleEffect(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onAppear {
            loader.load(urlString, preset: preset)
        }
    }
}

// MARK: - 设置项

enum Settings {
    static let speed = "playback.speed"
    static let qualityCap = "playback.qualityCap"
    static let autoNext = "playback.autoNext"
    static let danmakuEnabled = "danmaku.enabled"
    static let danmakuArea = "danmaku.area"
    static let danmakuOpacity = "danmaku.opacity"
    static let danmakuSize = "danmaku.size"
    static let searchHistory = "library.searchHistory"
    static let lastEpisode = "library.lastEpisode"

    /// 可选倍速，和 HGTV 一致
    static let speeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    /// 清晰度档位，从高到低
    static let qualities = ["1080p", "720p", "540p", "480p", "360p"]

    static var speedLabel: String {
        let value = UserDefaults.standard.double(forKey: speed)
        return value > 0 ? "\(formatSpeed(value))×" : "1×"
    }

    static func formatSpeed(_ value: Double) -> String {
        let text = String(format: "%.2f", value)
        return text.hasSuffix(".00") ? String(text.dropLast(3)) : (text.hasSuffix("0") ? String(text.dropLast(1)) : text)
    }

    /// 记一下每部剧上次看到第几集，详情页据此标"正在看"
    static func lastEpisode(of seriesId: String) -> Int {
        UserDefaults.standard.dictionary(forKey: lastEpisode)?[seriesId] as? Int ?? 0
    }

    static func setLastEpisode(_ index: Int, of seriesId: String) {
        var map = UserDefaults.standard.dictionary(forKey: lastEpisode) as? [String: Int] ?? [:]
        map[seriesId] = index
        // 最多记 300 部，防止无限长大
        if map.count > 300, let oldest = map.keys.sorted().first {
            map.removeValue(forKey: oldest)
        }
        UserDefaults.standard.set(map, forKey: lastEpisode)
    }

    static var searchHistoryList: [String] {
        UserDefaults.standard.stringArray(forKey: searchHistory) ?? []
    }

    static func addSearchTerm(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = searchHistoryList.filter { $0 != trimmed }
        list.insert(trimmed, at: 0)
        if list.count > 20 { list = Array(list.prefix(20)) }
        UserDefaults.standard.set(list, forKey: searchHistory)
    }

    static func clearSearchHistory() {
        UserDefaults.standard.removeObject(forKey: searchHistory)
    }
}
