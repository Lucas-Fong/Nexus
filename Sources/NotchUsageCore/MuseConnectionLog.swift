import Foundation
import OSLog

struct MuseConnectionIssue: Sendable {
    enum Kind: String {
        case authorization = "网页登录授权被拒绝"
        case timeout = "请求超时"
        case tls = "TLS 或证书校验失败"
        case dns = "域名解析失败"
        case transport = "网络连接失败"
        case gateway = "Muse 服务返回错误"
        case offline = "Muse CLI 报告离线"
        case processExit = "Muse CLI 进程退出"
        case missingCLI = "找不到 muse-cli"
        case launch = "无法启动 Muse CLI"
        case pipe = "无法向 Muse CLI 提交请求"
        case response = "Muse CLI 未返回预期结果"
    }

    enum Stage: String {
        case session = "网页会话"
        case login = "网页登录校验"
        case gatewayToken = "网关授权"
        case launch = "启动命令行"
        case openChat = "打开主聊天"
        case send = "提交消息"
        case gateway = "维持连接"
    }

    let kind: Kind
    let stage: Stage
    let httpStatus: Int?

    init(_ kind: Kind, at stage: Stage, httpStatus: Int? = nil) {
        self.kind = kind
        self.stage = stage
        self.httpStatus = httpStatus
    }

    var description: String {
        let text = "\(stage.rawValue) · \(kind.rawValue)"
        return httpStatus.map { "\(text)（HTTP \($0)）" } ?? text
    }

    var isRetryable: Bool {
        switch kind {
        case .timeout, .tls, .dns, .transport, .offline, .processExit, .pipe:
            true
        case .gateway:
            httpStatus.map { $0 == 429 || (500...599).contains($0) } ?? true
        case .authorization, .missingCLI, .launch, .response:
            false
        }
    }

    static func classify(
        _ detail: String?,
        kind: String? = nil,
        status: Int? = nil,
        at defaultStage: Stage,
        fallback: Kind = .response
    ) -> Self {
        // Only recognize fixed categories and status codes. The upstream text can contain session data.
        let detail = detail?.lowercased() ?? ""
        let knownEndpoints: [(String, Stage)] = [
            ("api/session -> ", .session), ("auth/check -> ", .login), ("hatch/token -> ", .gatewayToken)
        ]
        var stage = defaultStage
        var status = status
        for (prefix, endpointStage) in knownEndpoints {
            guard let endpoint = detail.range(of: prefix) else { continue }
            stage = endpointStage
            status = status ?? Int(detail[endpoint.upperBound...].prefix(3))
            break
        }
        let httpStatus = status.flatMap { (100...599).contains($0) ? $0 : nil }

        let category: Kind
        switch kind {
        case "auth" where httpStatus == nil || httpStatus == 401 || httpStatus == 403:
            category = .authorization
        case "gateway", "not_found":
            category = .gateway
        case "timeout":
            category = .timeout
        default:
            if httpStatus == 401 || httpStatus == 403 {
                category = .authorization
            } else if httpStatus != nil {
                category = .gateway
            } else if detail.contains("timed out") || detail.contains("timeout") {
                category = .timeout
            } else if detail.contains("ssl") || detail.contains("tls") || detail.contains("certificate") {
                category = .tls
            } else if detail.contains("could not resolve") || detail.contains("name resolution") {
                category = .dns
            } else if detail.contains("connection refused") || detail.contains("connection reset")
                        || detail.contains("websocket") || detail.contains("network is unreachable") {
                category = .transport
            } else {
                category = fallback
            }
        }
        return Self(category, at: stage, httpStatus: httpStatus)
    }
}

@MainActor
final class MuseConnectionLog {
    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/\(NexusEdition.current.dataDirectoryName)", isDirectory: true)
            .appendingPathComponent("MuseConnection.log")
    }

    let url: URL
    private let maximumEntries = 300
    private let formatter = ISO8601DateFormatter()
    private let logger = Logger(subsystem: NexusEdition.current.dataDirectoryName, category: "MuseConnection")

    init(url: URL) {
        self.url = url
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func record(_ description: String) {
        let entry = "\(formatter.string(from: .now))  \(description)\n"
        do {
            var previous: [Substring] = []
            if FileManager.default.fileExists(atPath: url.path) {
                previous = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
            }
            let entries = previous.suffix(maximumEntries - 1)
            let data = entries.isEmpty ? entry : entries.joined(separator: "\n") + "\n" + entry
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            logger.error("无法写入 Muse 连接日志")
        }
    }
}
