import Foundation
import NotchUsageCore

@MainActor
enum PicGoCoreWorkerTests {
    static func run() async {
        TestCase.run("PicGo Core Worker：定位已安装的 PicGo Electron 运行时") {
            let appBundle = URL(fileURLWithPath: "/Applications/PicGo.app", isDirectory: true)
            let executable = appBundle.appendingPathComponent("Contents/MacOS/PicGo")
            let archive = appBundle.appendingPathComponent("Contents/Resources/app.asar")
            let modules = appBundle.appendingPathComponent("Contents/Resources/app.asar/node_modules")
            let locator = PicGoCoreRuntimeLocator(
                appBundleURL: appBundle,
                isExecutable: { $0 == executable },
                pathExists: { $0 == archive }
            )

            let runtime = try locator.locate()

            TestCase.expectEqual(runtime.executableURL, executable)
            TestCase.expectEqual(runtime.nodeModulesPath, modules.path)
        }

        TestCase.run("PicGo Core Worker：缺少运行时不会退回 npx") {
            let locator = PicGoCoreRuntimeLocator(
                appBundleURL: URL(fileURLWithPath: "/Applications/PicGo.app", isDirectory: true),
                isExecutable: { _ in false },
                pathExists: { _ in false }
            )

            do {
                _ = try locator.locate()
                TestCase.expectEqual(true, false)
            } catch let error as PicGoCoreWorkerError {
                TestCase.expectEqual(error, .runtimeUnavailable)
            }
        }

        await TestCase.run("PicGo Core Worker：就绪检查复用同一常驻实例") {
            let runtime = PicGoCoreRuntime(
                executableURL: URL(fileURLWithPath: "/Applications/PicGo.app/Contents/MacOS/PicGo"),
                nodeModulesPath: "/Applications/PicGo.app/Contents/Resources/app.asar/node_modules"
            )
            let launcher = RecordingPicGoCoreWorkerLauncher()
            let worker = PicGoCoreWorker(
                runtimeLocator: StaticPicGoCoreRuntimeLocator(runtime: runtime),
                scriptResolver: StaticPicGoCoreWorkerScriptResolver(scriptURL: URL(fileURLWithPath: "/safe/PicGoCoreWorker.cjs")),
                launcher: launcher,
                tokenFactory: { "worker-token" }
            )

            try await worker.ensureReady()
            try await worker.ensureReady()

            TestCase.expectEqual(await launcher.launchConfigurations.count, 1)
            TestCase.expectEqual(await launcher.launchConfigurations.first?.token, "worker-token")
        }

        await TestCase.run("PicGo Core Worker：请求连接失败时仅重启一次") {
            let runtime = PicGoCoreRuntime(
                executableURL: URL(fileURLWithPath: "/Applications/PicGo.app/Contents/MacOS/PicGo"),
                nodeModulesPath: "/Applications/PicGo.app/Contents/Resources/app.asar/node_modules"
            )
            let launcher = RecordingPicGoCoreWorkerLauncher()
            let worker = PicGoCoreWorker(
                runtimeLocator: StaticPicGoCoreRuntimeLocator(runtime: runtime),
                scriptResolver: StaticPicGoCoreWorkerScriptResolver(scriptURL: URL(fileURLWithPath: "/safe/PicGoCoreWorker.cjs")),
                launcher: launcher,
                tokenFactory: { "worker-token" }
            )

            do {
                _ = try await worker.upload(
                    image: URL(fileURLWithPath: "/private/tmp/image.png"),
                    configurationURL: URL(fileURLWithPath: "/private/tmp/picgo-runtime.json")
                )
                TestCase.expectEqual(true, false)
            } catch let error as PicGoCoreWorkerError {
                TestCase.expectEqual(error, .requestFailed)
            } catch {
                TestCase.expectEqual(true, false)
            }

            TestCase.expectEqual(await launcher.launchConfigurations.count, 2)
            TestCase.expectEqual(await launcher.stopCount, 1)
        }

        TestCase.run("PicGo Core Worker：仅接受可读的包内脚本") {
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("Nexus-PicGoCoreWorkerTests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let scriptURL = directory.appendingPathComponent("PicGoCoreWorker.cjs")
            TestCase.expectEqual(FileManager.default.createFile(atPath: scriptURL.path, contents: Data("'use strict';".utf8)), true)

            let resolver = PicGoCoreWorkerScriptResolver(resourceDirectoryURL: directory)
            TestCase.expectEqual(try resolver.resolve(), scriptURL)

            do {
                _ = try PicGoCoreWorkerScriptResolver(resourceDirectoryURL: nil).resolve()
                TestCase.expectEqual(true, false)
            } catch let error as PicGoCoreWorkerError {
                TestCase.expectEqual(error, .workerScriptUnavailable)
            }
        }

        TestCase.run("PicGo Core Worker：上传请求仅携带随机令牌头") {
            let request = try PicGoCoreWorkerRequestFactory.uploadRequest(
                endpoint: URL(string: "http://127.0.0.1:45861/upload")!,
                token: "worker-token",
                imageURL: URL(fileURLWithPath: "/private/tmp/image.png"),
                configurationURL: URL(fileURLWithPath: "/private/tmp/picgo-runtime.json")
            )

            TestCase.expectEqual(request.httpMethod, "POST")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "X-Nexus-PicGo-Token"), "worker-token")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), nil)
        }
    }
}

private struct StaticPicGoCoreRuntimeLocator: PicGoCoreRuntimeLocating {
    let runtime: PicGoCoreRuntime

    func locate() throws -> PicGoCoreRuntime { runtime }
}

private struct StaticPicGoCoreWorkerScriptResolver: PicGoCoreWorkerScriptResolving {
    let scriptURL: URL

    func resolve() throws -> URL { scriptURL }
}

private actor RecordingPicGoCoreWorkerLauncher: PicGoCoreWorkerLaunching {
    private(set) var launchConfigurations: [PicGoCoreWorkerLaunchConfiguration] = []
    private let stopRecorder = PicGoCoreWorkerStopRecorder()

    var stopCount: Int { stopRecorder.count }

    func launch(_ configuration: PicGoCoreWorkerLaunchConfiguration) async throws -> PicGoCoreWorkerLaunch {
        launchConfigurations.append(configuration)
        return .init(
            endpoint: URL(string: "http://127.0.0.1:45861/upload")!,
            token: configuration.token,
            stop: { [stopRecorder] in stopRecorder.record() }
        )
    }
}

private final class PicGoCoreWorkerStopRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedCount = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCount
    }

    func record() {
        lock.lock()
        storedCount += 1
        lock.unlock()
    }
}
