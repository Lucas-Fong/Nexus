import Darwin
import Foundation

public enum PicGoCoreWorkerError: Error, Equatable, Sendable {
    case runtimeUnavailable
    case workerScriptUnavailable
    case invalidLaunch
    case launchFailed
    case readinessTimedOut
    case invalidRequest
    case requestFailed
    case invalidResponse
}

public struct PicGoCoreRuntime: Equatable, Sendable {
    public let executableURL: URL
    public let nodeModulesPath: String

    public init(executableURL: URL, nodeModulesPath: String) {
        self.executableURL = executableURL
        self.nodeModulesPath = nodeModulesPath
    }
}

public protocol PicGoCoreRuntimeLocating: Sendable {
    func locate() throws -> PicGoCoreRuntime
}

/// PicGo for macOS bundles Electron and PicGo Core. Electron's Node mode loads that bundled Core
/// without starting the PicGo GUI and without an npm/npx download.
public struct PicGoCoreRuntimeLocator: PicGoCoreRuntimeLocating, Sendable {
    private let appBundleURL: URL
    private let isExecutable: @Sendable (URL) -> Bool
    private let pathExists: @Sendable (URL) -> Bool

    public init(
        appBundleURL: URL = URL(fileURLWithPath: "/Applications/PicGo.app", isDirectory: true),
        isExecutable: @escaping @Sendable (URL) -> Bool = { url in
            FileManager.default.isExecutableFile(atPath: url.path)
        },
        pathExists: @escaping @Sendable (URL) -> Bool = { url in
            FileManager.default.fileExists(atPath: url.path)
        }
    ) {
        self.appBundleURL = appBundleURL
        self.isExecutable = isExecutable
        self.pathExists = pathExists
    }

    public func locate() throws -> PicGoCoreRuntime {
        let executableURL = appBundleURL.appendingPathComponent("Contents/MacOS/PicGo")
        // Electron resolves `app.asar/node_modules` as a virtual path at runtime. Validate the
        // actual archive on disk, then hand the virtual node_modules path to NODE_PATH.
        let archiveURL = appBundleURL.appendingPathComponent("Contents/Resources/app.asar")
        guard isExecutable(executableURL), pathExists(archiveURL) else {
            throw PicGoCoreWorkerError.runtimeUnavailable
        }
        return .init(
            executableURL: executableURL,
            nodeModulesPath: archiveURL.appendingPathComponent("node_modules").path
        )
    }
}

public protocol PicGoCoreWorkerScriptResolving: Sendable {
    func resolve() throws -> URL
}

public struct PicGoCoreWorkerScriptResolver: PicGoCoreWorkerScriptResolving, Sendable {
    private let resourceDirectoryURL: URL?

    public init(resourceDirectoryURL: URL? = Bundle.main.resourceURL) {
        self.resourceDirectoryURL = resourceDirectoryURL
    }

    public func resolve() throws -> URL {
        guard let resourceDirectoryURL else {
            throw PicGoCoreWorkerError.workerScriptUnavailable
        }
        let scriptURL = resourceDirectoryURL.appendingPathComponent("PicGoCoreWorker.cjs")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: scriptURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: scriptURL.path) else {
            throw PicGoCoreWorkerError.workerScriptUnavailable
        }
        return scriptURL
    }
}

public struct PicGoCoreWorkerLaunchConfiguration: Equatable, Sendable {
    public let runtime: PicGoCoreRuntime
    public let scriptURL: URL
    public let token: String

    public init(runtime: PicGoCoreRuntime, scriptURL: URL, token: String) {
        self.runtime = runtime
        self.scriptURL = scriptURL
        self.token = token
    }
}

public struct PicGoCoreWorkerLaunch: Sendable {
    public let endpoint: URL
    public let token: String
    public let stop: @Sendable () -> Void

    public init(endpoint: URL, token: String, stop: @escaping @Sendable () -> Void) {
        self.endpoint = endpoint
        self.token = token
        self.stop = stop
    }
}

public protocol PicGoCoreWorkerLaunching: Sendable {
    func launch(_ configuration: PicGoCoreWorkerLaunchConfiguration) async throws -> PicGoCoreWorkerLaunch
}

private final class PicGoCoreWorkerProcessBox: @unchecked Sendable {
    private let process: Process
    private let output: Pipe

    init(process: Process, output: Pipe) {
        self.process = process
        self.output = output
    }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(0.25)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            _ = Darwin.kill(process.processIdentifier, SIGKILL)
        }
        output.fileHandleForReading.closeFile()
    }
}

private final class PicGoCoreWorkerReadyLineBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Data, Error>?

    func store(_ result: Result<Data, Error>) {
        lock.lock()
        self.result = result
        lock.unlock()
    }

    func read() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let result else { throw PicGoCoreWorkerError.invalidLaunch }
        return try result.get()
    }
}

public struct FoundationPicGoCoreWorkerLauncher: PicGoCoreWorkerLaunching, Sendable {
    private let readinessTimeout: TimeInterval
    private let environment: [String: String]

    public init(
        readinessTimeout: TimeInterval = 8,
        environment: [String: String] = LocalCLIEnvironment.resolved()
    ) {
        self.readinessTimeout = readinessTimeout
        self.environment = environment
    }

    public func launch(_ configuration: PicGoCoreWorkerLaunchConfiguration) async throws -> PicGoCoreWorkerLaunch {
        let process = Process()
        let output = Pipe()
        process.executableURL = configuration.runtime.executableURL
        process.arguments = [configuration.scriptURL.path]
        var childEnvironment = environment
        childEnvironment["ELECTRON_RUN_AS_NODE"] = "1"
        childEnvironment["NODE_PATH"] = configuration.runtime.nodeModulesPath
        childEnvironment["NEXUS_PICGO_WORKER_TOKEN"] = configuration.token
        process.environment = childEnvironment
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw PicGoCoreWorkerError.launchFailed
        }
        let box = PicGoCoreWorkerProcessBox(process: process, output: output)
        do {
            let readyData = try Self.readReadyLine(
                from: output.fileHandleForReading,
                timeout: readinessTimeout
            )
            let payload = try JSONDecoder().decode(ReadyPayload.self, from: readyData)
            guard (1...65_535).contains(payload.port),
                  let endpoint = URL(string: "http://127.0.0.1:\(payload.port)/upload") else {
                throw PicGoCoreWorkerError.invalidLaunch
            }
            return .init(endpoint: endpoint, token: configuration.token, stop: { box.stop() })
        } catch let error as PicGoCoreWorkerError {
            box.stop()
            throw error
        } catch {
            box.stop()
            throw PicGoCoreWorkerError.invalidLaunch
        }
    }

    private struct ReadyPayload: Decodable {
        let port: Int
    }

    private static func readReadyLine(from handle: FileHandle, timeout: TimeInterval) throws -> Data {
        let semaphore = DispatchSemaphore(value: 0)
        let box = PicGoCoreWorkerReadyLineBox()
        DispatchQueue.global(qos: .utility).async {
            do {
                var line = Data()
                while true {
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { throw PicGoCoreWorkerError.invalidLaunch }
                    line.append(chunk)
                    if let newline = line.firstIndex(of: 0x0A) {
                        box.store(.success(line.prefix(upTo: newline)))
                        semaphore.signal()
                        return
                    }
                    guard line.count <= 8_192 else { throw PicGoCoreWorkerError.invalidLaunch }
                }
            } catch {
                box.store(.failure(error))
                semaphore.signal()
            }
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            throw PicGoCoreWorkerError.readinessTimedOut
        }
        return try box.read()
    }
}

public enum PicGoCoreWorkerRequestFactory {
    private struct Payload: Encodable {
        let imagePath: String
        let configurationPath: String
    }

    public static func uploadRequest(
        endpoint: URL,
        token: String,
        imageURL: URL,
        configurationURL: URL
    ) throws -> URLRequest {
        guard endpoint.host == "127.0.0.1",
              endpoint.path == "/upload",
              !token.isEmpty,
              imageURL.isFileURL,
              configurationURL.isFileURL else {
            throw PicGoCoreWorkerError.invalidRequest
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Nexus-PicGo-Token")
        request.httpBody = try JSONEncoder().encode(
            Payload(imagePath: imageURL.path, configurationPath: configurationURL.path)
        )
        return request
    }
}

public actor PicGoCoreWorker {
    private struct UploadResponse: Decodable {
        let success: Bool
        let url: String?
    }

    private let runtimeLocator: any PicGoCoreRuntimeLocating
    private let scriptResolver: any PicGoCoreWorkerScriptResolving
    private let launcher: any PicGoCoreWorkerLaunching
    private let tokenFactory: @Sendable () -> String
    private let session: URLSession
    private var launch: PicGoCoreWorkerLaunch?

    public init(
        runtimeLocator: any PicGoCoreRuntimeLocating = PicGoCoreRuntimeLocator(),
        scriptResolver: any PicGoCoreWorkerScriptResolving = PicGoCoreWorkerScriptResolver(),
        launcher: any PicGoCoreWorkerLaunching = FoundationPicGoCoreWorkerLauncher(),
        tokenFactory: @escaping @Sendable () -> String = { UUID().uuidString },
        session: URLSession = .shared
    ) {
        self.runtimeLocator = runtimeLocator
        self.scriptResolver = scriptResolver
        self.launcher = launcher
        self.tokenFactory = tokenFactory
        self.session = session
    }

    public func ensureReady() async throws {
        guard launch == nil else { return }
        let runtime = try runtimeLocator.locate()
        let scriptURL = try scriptResolver.resolve()
        let token = tokenFactory().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw PicGoCoreWorkerError.invalidLaunch }
        let started = try await launcher.launch(.init(runtime: runtime, scriptURL: scriptURL, token: token))
        guard started.token == token,
              started.endpoint.host == "127.0.0.1",
              started.endpoint.path == "/upload" else {
            started.stop()
            throw PicGoCoreWorkerError.invalidLaunch
        }
        launch = started
    }

    public func upload(image: URL, configurationURL: URL) async throws -> URL {
        try await ensureReady()
        do {
            return try await sendUpload(image: image, configurationURL: configurationURL)
        } catch let error as PicGoCoreWorkerError where error == .requestFailed {
            // A local Worker can disappear after macOS reclaims it. Replace only this process and
            // retry the request once; do not turn upload failures into an unbounded retry loop.
            shutdown()
            try await ensureReady()
            return try await sendUpload(image: image, configurationURL: configurationURL)
        }
    }

    private func sendUpload(image: URL, configurationURL: URL) async throws -> URL {
        guard let launch else { throw PicGoCoreWorkerError.invalidLaunch }
        let request = try PicGoCoreWorkerRequestFactory.uploadRequest(
            endpoint: launch.endpoint,
            token: launch.token,
            imageURL: image,
            configurationURL: configurationURL
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw PicGoCoreWorkerError.requestFailed
        }
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              let payload = try? JSONDecoder().decode(UploadResponse.self, from: data),
              payload.success,
              let urlText = payload.url,
              let hostedURL = URL(string: urlText),
              CollectionURLValidator.source(from: hostedURL.absoluteString) != nil else {
            throw PicGoCoreWorkerError.invalidResponse
        }
        return hostedURL
    }

    public func shutdown() {
        launch?.stop()
        launch = nil
    }
}

extension PicGoCoreWorker: PicGoImageHosting {}
