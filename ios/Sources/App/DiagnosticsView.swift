import SwiftUI
import UIKit

// 诊断页：展示核心 core.info（版本 / mediaBaseUrl / capabilities 等）+ 启动状态，
// 支持一键复制整份诊断 JSON；如果带 -AutoDiagnose 启动过，还会展示落盘的自检报告。

struct DiagnosticsView: View {
    let api: CoreAPI

    @EnvironmentObject var app: AppState
    @State private var info: CoreInfo?
    @State private var errorMessage: String?
    @State private var loading = false
    @State private var autoReport: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                statusGroup
                if let info {
                    infoGroup(info)
                } else if let message = errorMessage {
                    ErrorRetryView(message: message) {
                        Task { await load() }
                    }
                } else {
                    LoadingView("正在读取 core.info…")
                }
                reportGroup
            }
            .padding(.vertical, 14)
        }
        .background(Palette.background)
        .navigationTitle("诊断")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    copyReport()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Palette.text)
                }
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("button.copyDiagnostics")
            }
        }
        .task {
            await load()
            autoReport = AutoDiagnose.readExisting()
        }
        .accessibilityIdentifier("screen.diagnostics")
    }

    // MARK: 数据

    private func load() async {
        loading = true
        errorMessage = nil
        do {
            info = try await api.coreInfo()
        } catch {
            errorMessage = error.localizedDescription
        }
        loading = false
    }

    private func snapshot() -> AutoDiagnose.Snapshot {
        AutoDiagnose.Snapshot(
            generatedAt: Date().timeIntervalSince1970,
            boot: AutoDiagnose.bootText(app.boot),
            liveCore: api.isLive,
            coreInfo: info ?? app.coreInfo,
            error: nil
        )
    }

    private func copyReport() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let text = (try? encoder.encode(snapshot()))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        UIPasteboard.general.string = text
        app.showToast("诊断信息已复制到剪贴板")
    }

    // MARK: 版面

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

    private func infoRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(Palette.textTertiary)
            Text(value.isEmpty ? "—" : value)
                .font(.system(size: 13))
                .foregroundColor(Palette.text)
                .textSelection(.enabled)
                .lineLimit(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var statusGroup: some View {
        group("启动状态") {
            infoRow("状态", AutoDiagnose.bootText(app.boot))
            infoRow("运行模式", app.isFixture ? "样本模式（FixtureCore，不联网）" : "真实核心（LiveCore）")
            infoRow("数据目录", AppState.dataDirectory().path)
        }
    }

    private func infoGroup(_ info: CoreInfo) -> some View {
        group("core.info") {
            infoRow("版本", "v\(info.version)（ABI \(info.abiVersion)）")
            infoRow("构建目标", info.target)
            infoRow("App 版本", info.appVersion)
            infoRow("媒体服务", info.mediaBaseUrl)
            infoRow("数据目录", info.dataDir)
            if let capabilities = info.capabilities, !capabilities.isEmpty {
                ForEach(Array(capabilities.keys).sorted(), id: \.self) { key in
                    if let value = capabilities[key] {
                        infoRow(key, Self.describe(value))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var reportGroup: some View {
        if let autoReport, !autoReport.isEmpty {
            group("自动诊断报告") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("启动参数带 -AutoDiagnose 时自动写入 Documents/diagnostic.json")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.textTertiary)
                    Text(autoReport)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    // MARK: JSONValue 展示

    static func describe(_ value: JSONValue) -> String {
        switch value {
        case .null:
            return "null"
        case .bool(let flag):
            return flag ? "true" : "false"
        case .number(let number):
            return number == number.rounded() && abs(number) < 1e12
                ? String(Int64(number))
                : String(number)
        case .string(let text):
            return text
        case .array(let items):
            return "[" + items.map(describe).joined(separator: ", ") + "]"
        case .object(let fields):
            return "{" + fields.sorted { $0.key < $1.key }
                .map { "\($0.key): \(describe($0.value))" }
                .joined(separator: ", ") + "}"
        }
    }
}
