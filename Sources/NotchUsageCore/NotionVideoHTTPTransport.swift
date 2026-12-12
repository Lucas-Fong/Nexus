import Foundation

/// Selects a working HTTPS client using a read before sending any writes.
public actor NotionVideoHTTPTransport: NotionHTTPTransport {
    private let primary: any NotionHTTPTransport
    private let alternate: any NotionHTTPTransport
    private var prefersAlternate = false

    public init(
        primary: any NotionHTTPTransport = URLSessionNotionHTTPTransport(),
        alternate: any NotionHTTPTransport = NotionCurlHTTPTransport()
    ) {
        self.primary = primary
        self.alternate = alternate
    }

    public func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        let selectedAlternate = prefersAlternate
        let current = selectedAlternate ? alternate : primary
        let isRead = request.httpMethod == "GET" ||
            (request.url?.host == "api.notion.com" && request.httpMethod == "POST" &&
             request.url?.path.hasSuffix("/query") == true)
        var attempt = request
        if isRead { attempt.timeoutInterval = min(10, attempt.timeoutInterval) }
        do {
            return try await current.send(attempt)
        } catch {
            guard isRead, Self.isConnectivityFailure(error) else { throw error }
            let other = selectedAlternate ? primary : alternate
            let response = try await other.send(attempt)
            prefersAlternate = !selectedAlternate
            return response
        }
    }

    private static func isConnectivityFailure(_ error: any Error) -> Bool {
        if let error = error as? NotionPageWriterError {
            return [.secureConnectionFailed, .requestTimedOut, .transportFailed].contains(error)
        }
        guard let error = error as? URLError else { return false }
        return [.secureConnectionFailed, .timedOut, .networkConnectionLost, .cannotConnectToHost,
                .cannotFindHost, .notConnectedToInternet, .dnsLookupFailed].contains(error.code)
    }
}

public struct NotionCurlHTTPTransport: NotionHTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try Self.perform(request) })
            }
        }
    }

    private static func perform(_ request: URLRequest) throws -> NotionHTTPResponse {
        guard let url = request.url, url.scheme == "https", url.user == nil,
              url.password == nil, url.port == nil,
              url.host == "api.notion.com" ||
                (NotionHostedVideoFile.isValid(url) && request.httpMethod == "GET" &&
                 request.value(forHTTPHeaderField: "Authorization") == nil) else {
            throw NotionPageWriterError.invalidConfiguration
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-notion-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }

        let responseFile = directory.appendingPathComponent("response")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        var arguments = [
            "-q", "--silent", "--proto", "=https", "--connect-timeout", "7",
            "--max-time", String(min(max(request.timeoutInterval, 1), 30)), "--max-filesize", "10000000",
            "--request", request.httpMethod ?? "GET", "--output", responseFile.path, "--write-out", "%{http_code}",
            "--config", "-"
        ]
        if let body = request.httpBody {
            let bodyFile = directory.appendingPathComponent("request")
            try body.write(to: bodyFile)
            arguments += ["--data-binary", "@"+bodyFile.path]
        }
        process.arguments = arguments

        // Keep authorization headers and signed file URLs out of the command line and diagnostics.
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let config = (request.allHTTPHeaderFields ?? [:]).map { name, value in
            "header = "+quoted(name+": "+value)+"\n"
        }.joined()+"url = "+quoted(url.absoluteString)+"\n"

        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(config.utf8))
        try input.fileHandleForWriting.close()
        let status = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 28 { throw NotionPageWriterError.requestTimedOut }
        if process.terminationStatus == 35 { throw NotionPageWriterError.secureConnectionFailed }
        guard process.terminationStatus == 0,
              let code = Int(String(decoding: status, as: UTF8.self)),
              let data = try? Data(contentsOf: responseFile) else {
            throw NotionPageWriterError.transportFailed
        }
        return .init(statusCode: code, body: data)
    }

    private static func quoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        return "\""+escaped+"\""
    }
}

enum NotionHostedVideoFile {
    static func isValid(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return false }
        return host == "prod-files-secure.s3.us-west-2.amazonaws.com" ||
            host == "secure.notion-static.com" || host.hasSuffix(".notion-static.com") ||
            (host.hasSuffix(".amazonaws.com") &&
             (url.path.hasPrefix("/secure.notion-static.com/") || url.path.hasPrefix("/prod-files-secure/")))
    }
}
