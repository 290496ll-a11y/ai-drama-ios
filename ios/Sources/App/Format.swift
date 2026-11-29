import Foundation

/// 数字格式化（海报角标等用）
enum Format {
    /// 播放量：12345 → "1.2万"；不足 1 万原样返回；0/负数返回空
    static func plays(_ count: Int) -> String {
        guard count > 0 else { return "" }
        if count >= 100_000_000 {
            let v = Double(count) / 100_000_000
            return v == v.rounded() ? "\(Int(v))亿" : String(format: "%.1f亿", v)
        }
        guard count >= 10_000 else { return "\(count)" }
        let v = Double(count) / 10_000
        return v == v.rounded() ? "\(Int(v))万" : String(format: "%.1f万", v)
    }
}
