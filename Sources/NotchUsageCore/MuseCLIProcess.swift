import Darwin
import Foundation

@MainActor
package protocol MuseCLIConnection: AnyObject {
    var records: AsyncStream<MuseCLIRecord> { get }
    func write(_ request: MuseCLIRequest) throws
    func stop()
}

@MainActor
final class MuseCLIProcess: MuseCLIConnection {
    let records: AsyncStream<MuseCLIRecord>
    private let process: Process
    private let input: FileHandle

    static func locatePython() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let homeBin = home.appendingPathComponent(".local/bin").path
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let bins = [homeBin, "/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
        for bin in bins where bin.hasPrefix("/") {
            let cli = URL(fileURLWithPath: bin).appendingPathComponent("muse-cli")
            guard FileManager.default.isExecutableFile(atPath: cli.path) else { continue }
            let binDirectory = cli.resolvingSymlinksInPath().deletingLastPathComponent()
            for name in ["python", "python3"] {
                let python = binDirectory.appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: python.path) { return python }
            }
        }
        return nil
    }

    init(python: URL) throws {
        let process = Process()
        let writes = Pipe()
        let reads = Pipe()
        self.process = process
        self.input = writes.fileHandleForWriting
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = writes
        process.standardOutput = reads
        process.standardError = FileHandle.nullDevice
        process.executableURL = python
        process.arguments = ["-I", "-m", "muse_cli.bridge"]
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "MUSE_CLI_DEMO")
        environment["MUSE_NO_UPDATE_CHECK"] = "1"
        process.environment = environment

        let (records, continuation) = AsyncStream.makeStream(of: MuseCLIRecord.self)
        self.records = records
        try process.run()
        let output = reads.fileHandleForReading
        Task.detached(priority: .utility) {
            defer {
                try? output.close()
                continuation.finish()
            }
            var pending = Data()
            let decoder = JSONDecoder()
            while true {
                let bytes = output.availableData
                guard !bytes.isEmpty else { return }
                pending.append(bytes)
                while let newline = pending.firstIndex(of: 10) {
                    if let record = try? decoder.decode(MuseCLIRecord.self, from: pending.prefix(upTo: newline)) {
                        continuation.yield(record)
                    }
                    pending.removeSubrange(...newline)
                }
                if pending.count > 4 * 1024 * 1024 { return }
            }
        }
    }

    func write(_ request: MuseCLIRequest) throws {
        try input.write(contentsOf: request.line())
    }

    func stop() {
        try? input.close()
        if process.isRunning { process.terminate() }
    }
}
