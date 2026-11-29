import Foundation
import LvguoCore

struct LvguoResult {
    let ok: Bool
    let data: [String: Any]
    let error: String?

    static func failure(_ msg: String) -> LvguoResult {
        LvguoResult(ok: false, data: [:], error: msg)
    }
}

/// lvguo-core 的 Swift 薄封装：全 JSON 进出，见 native/lvguo-core 同目录的 API_SPEC.md
enum Lvguo {
    /// 初始化核心上下文（进程内只调一次）
    @discardableResult
    static func initCore(dataDir: String) -> String? {
        let cfg = "{\"dataDir\":\"\(dataDir)\",\"hostKind\":\"phone\"}"
        guard let p = lvguo_init(cfg) else { return nil }
        defer { lvguo_free(p) }
        return String(cString: p)
    }

    /// 启动核心内嵌 HTTP 服务（/media/:vid.mp4 与 /api/*），重复调用无害
    @discardableResult
    static func startHTTP() -> String? {
        let caps = "{\"desktop\":false,\"download\":false,\"nativePlayer\":false,\"gpuShaders\":false,\"coreUpdate\":false}"
        guard let p = lvguo_start_http("127.0.0.1:0", nil, caps) else { return nil }
        defer { lvguo_free(p) }
        return String(cString: p)
    }

    /// 同步调用 Core Action——内部有网络 IO，务必在后台线程调用
    static func call(_ action: String, _ params: [String: Any] = [:]) -> LvguoResult {
        let json: String
        if let d = try? JSONSerialization.data(withJSONObject: params) {
            json = String(data: d, encoding: .utf8) ?? "{}"
        } else {
            json = "{}"
        }
        guard let p = lvguo_call(action, json) else {
            return .failure("lvguo_call 返回空指针")
        }
        defer { lvguo_free(p) }
        let raw = String(cString: p)
        guard
            let d = raw.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        else {
            return .failure("响应不是合法 JSON: \(raw.prefix(200))")
        }
        return LvguoResult(
            ok: (obj["ok"] as? Bool) ?? false,
            data: obj["data"] as? [String: Any] ?? [:],
            error: obj["error"] as? String
        )
    }
}

extension Lvguo {
    /// 把同步 C 调用丢到后台线程跑，供 async 上下文 await
    static func bg(_ work: @escaping () -> LvguoResult) async -> LvguoResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: work())
            }
        }
    }
}
