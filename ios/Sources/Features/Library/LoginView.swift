import SwiftUI

@MainActor
final class LoginModel: ObservableObject {
    enum Mode: String, CaseIterable {
        case qr = "扫码登录"
        case phone = "手机号登录"
    }

    enum QrState: Equatable {
        case loading, waiting, scanned, confirmed, expired
        case failed(String)
    }

    @Published var mode: Mode = .qr
    @Published private(set) var qrImage: UIImage?
    @Published private(set) var qrState: QrState = .loading
    @Published var phone = ""
    @Published var code = ""
    @Published private(set) var cooldown = 0
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var mfaNumber: String?
    @Published private(set) var mfaContent: String?
    @Published private(set) var succeeded = false

    private let api: CoreAPI
    private var token = ""
    private var sessionId = ""
    private var pollTask: Task<Void, Never>?
    private var cooldownTask: Task<Void, Never>?
    private var pendingRetries = 0

    init(api: CoreAPI) {
        self.api = api
    }

    var qrStatusText: String {
        switch qrState {
        case .loading: return "正在获取二维码…"
        case .waiting: return "请用红果短剧 App 扫码"
        case .scanned: return "已扫码，请在手机上确认"
        case .confirmed: return "登录成功"
        case .expired: return "二维码已过期，正在刷新…"
        case .failed(let text): return text
        }
    }

    var qrFailed: Bool {
        if case .failed = qrState { return true }
        return false
    }

    // MARK: 扫码

    func startQr() async {
        stop()
        qrState = .loading
        do {
            let start = try await api.qrStart()
            token = start.token
            qrImage = Self.image(fromDataURL: start.qr)
            guard qrImage != nil else {
                qrState = .failed("二维码解析失败")
                return
            }
            qrState = .waiting
            pollQr()
        } catch {
            qrState = .failed(error.localizedDescription)
        }
    }

    private func pollQr() {
        let api = self.api
        let token = self.token
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                guard let result = try? await api.qrPoll(token: token) else { continue }
                switch result.state {
                case "waiting":
                    qrState = .waiting
                case "scanned":
                    qrState = .scanned
                case "confirmed":
                    qrState = .confirmed
                    succeeded = true
                    return
                case "expired", "canceled":
                    // 过期自动刷新
                    qrState = .expired
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled, mode == .qr else { return }
                    await startQr()
                    return
                default:
                    break
                }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        cooldownTask?.cancel()
        cooldownTask = nil
    }

    private static func image(fromDataURL dataURL: String) -> UIImage? {
        guard let comma = dataURL.firstIndex(of: ","), dataURL[..<comma].contains("base64"),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              let image = UIImage(data: data) else { return nil }
        return image
    }

    // MARK: 手机号

    func sendCode() async {
        let number = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard number.count >= 11 else {
            message = "请输入正确的手机号"
            return
        }
        busy = true
        message = nil
        do {
            let result = try await api.phoneSend(phone: number, sessionId: sessionId)
            sessionId = result.sessionId
            startCooldown()
        } catch {
            message = error.localizedDescription
        }
        busy = false
    }

    private func startCooldown() {
        cooldownTask?.cancel()
        cooldown = 60
        cooldownTask = Task {
            while cooldown > 0, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                cooldown -= 1
            }
        }
    }

    func login() async {
        guard code.count >= 4 else {
            message = "请输入验证码"
            return
        }
        busy = true
        message = nil
        pendingRetries = 0
        await handle {
            try await api.phoneLogin(sessionId: sessionId, code: code)
        }
        busy = false
    }

    func verifyMfa() async {
        busy = true
        message = nil
        pendingRetries = 0
        await handle {
            try await api.phoneVerify(sessionId: sessionId)
        }
        busy = false
    }

    private func handle(_ work: () async throws -> PhoneLoginResult) async {
        do {
            let result = try await work()
            switch result.status {
            case "ok":
                succeeded = true
            case "mfa":
                mfaNumber = result.number
                mfaContent = result.content
                message = nil
            case "pending":
                // 上行短信还没被平台确认，稍后再查
                pendingRetries += 1
                if pendingRetries > 3 {
                    message = "还没收到短信确认，请确认已按提示发送后再试"
                    return
                }
                try await Task.sleep(nanoseconds: 3_000_000_000)
                await handle { try await api.phoneVerify(sessionId: sessionId) }
            default:
                message = "登录未完成（\(result.status)），请重试"
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: LoginModel
    @State private var confirmSend = false

    init(api: CoreAPI) {
        _model = StateObject(wrappedValue: LoginModel(api: api))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    HStack(spacing: 8) {
                        ForEach(LoginModel.Mode.allCases, id: \.rawValue) { item in
                            Chip(label: item.rawValue, selected: model.mode == item) {
                                model.mode = item
                                if item == .qr, model.qrFailed {
                                    Task { await model.startQr() }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    switch model.mode {
                    case .qr: qrSection
                    case .phone: phoneSection
                    }
                    Text("这是第三方客户端，扫码和验证码都由红果官方校验，账号密码不经过本应用。\n浏览和播放不需要登录；登录只是为了把收藏、历史和预约同步到云端。")
                        .font(.system(size: 12))
                        .lineSpacing(4)
                        .foregroundColor(Palette.textTertiary)
                        .padding(.top, 8)
                        .accessibilityIdentifier("text.loginNotice")
                }
                .padding(20)
            }
            .background(Palette.background)
            .navigationTitle("登录红果账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Palette.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("button.closeLogin")
                }
            }
            .confirmationDialog("向 \(model.phone) 发送验证码？", isPresented: $confirmSend, titleVisibility: .visible) {
                Button("发送验证码") {
                    Task { await model.sendCode() }
                }
            }
            .task { await model.startQr() }
            .onDisappear { model.stop() }
            .onChange(of: model.succeeded) { ok in
                guard ok else { return }
                Task {
                    await app.refreshAccount()
                    app.showToast("登录成功")
                    dismiss()
                }
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private var qrSection: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Palette.cream)
                    .frame(width: 236, height: 236)
                    .shadow(color: .black.opacity(0.32), radius: 10, x: 4, y: 6)
                if let image = model.qrImage {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 208, height: 208)
                        .accessibilityIdentifier("image.qr")
                } else {
                    ProgressView()
                        .tint(Palette.ink)
                }
                switch model.qrState {
                case .scanned:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 56))
                        .foregroundColor(Color(hex: 0x3E9B5F))
                case .expired, .loading:
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 44))
                        .foregroundColor(Palette.ink.opacity(0.6))
                default:
                    EmptyView()
                }
            }
            .padding(.top, 8)
            Text(model.qrStatusText)
                .font(.system(size: 14))
                .foregroundColor(model.qrFailed ? Palette.danger : Palette.textSecondary)
                .multilineTextAlignment(.center)
            if model.qrFailed {
                PillButton(title: "重新获取", systemImage: "arrow.clockwise") {
                    Task { await model.startQr() }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var phoneSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("手机号")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                TextField("11 位手机号", text: $model.phone)
                    .keyboardType(.numberPad)
                    .textContentType(.telephoneNumber)
                    .foregroundColor(Palette.text)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .neuInset(shape: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityIdentifier("field.phone")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("验证码")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textTertiary)
                HStack(spacing: 10) {
                    TextField("短信验证码", text: $model.code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .foregroundColor(Palette.text)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .neuInset(shape: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityIdentifier("field.code")
                    Button {
                        confirmSend = true
                    } label: {
                        Text(model.cooldown > 0 ? "\(model.cooldown)s" : "获取验证码")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(model.cooldown > 0 ? Palette.textTertiary : Palette.text)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .neuRaised(shape: Capsule())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(model.cooldown > 0 || model.busy)
                    .accessibilityIdentifier("button.sendCode")
                }
            }
            if let number = model.mfaNumber, let content = model.mfaContent {
                VStack(alignment: .leading, spacing: 8) {
                    Text("平台要求再验证一步")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Palette.text)
                    Text("请用本机号码发送一条短信\n收件号码：\(number)\n短信内容：\(content)")
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundColor(Palette.textSecondary)
                    PillButton(title: "我已发送，继续验证") {
                        Task { await model.verifyMfa() }
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .neuInset(shape: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if let message = model.message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundColor(Palette.danger)
                    .accessibilityIdentifier("text.loginMessage")
            }
            PillButton(title: model.busy ? "登录中…" : "登录", systemImage: "arrow.right.circle.fill", prominent: true) {
                Task { await model.login() }
            }
            .disabled(model.busy)
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
    }
}
