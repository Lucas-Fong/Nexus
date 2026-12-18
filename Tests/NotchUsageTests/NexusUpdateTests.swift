import Foundation
import NotchUsageCore

@MainActor
enum NexusUpdateTests {
    static func run() async {
        editionTests()
        await betaUpdateTests()

        await TestCase.run("支持页检查更新以最新正式标签为准") {
            let checker = NexusUpdateChecker(transport: { path in
                guard path == "tags?per_page=100" else { throw URLError(.unsupportedURL) }
                return response(200, #"[{"name":"v1.6.0"},{"name":"v1.7.0"},{"name":"v2.0.0-rc.1"}]"#)
            })
            let state = try await checker.check(currentVersion: "1.7.0")
            TestCase.expectEqual(state, .upToDate)
        }

        await TestCase.run("支持页按数字比较版本并链接到有 DMG 的发布页") {
            let checker = NexusUpdateChecker(transport: { path in
                switch path {
                case "tags?per_page=100":
                    response(200, #"[{"name":"v1.9.0"},{"name":"v1.10.0"},{"name":"v2.0.0-beta"}]"#)
                case "releases/tags/v1.10.0":
                    response(200, #"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"assets":[{"name":"Nexus-1.10.0.dmg","state":"uploaded"}]}"#)
                default:
                    response(404, "{}")
                }
            })
            let state = try await checker.check(currentVersion: "1.9.0")
            TestCase.expectEqual(state, .updateAvailable(
                version: "1.10.0", page: URL(string: "https://github.com/Lucas-Fong/Nexus/releases/tag/v1.10.0")!,
                hasDownload: true
            ))
        }

        await TestCase.run("只有正式标签、没有发布安装包时仍报告发现新版") {
            let checker = NexusUpdateChecker(transport: { path in
                path == "tags?per_page=100" ? response(200, #"[{"name":"v1.7.0"}]"#) : response(404, "{}")
            })
            let state = try await checker.check(currentVersion: "1.6.0")
            TestCase.expectEqual(state, .updateAvailable(
                version: "1.7.0", page: URL(string: "https://github.com/Lucas-Fong/Nexus/tree/v1.7.0")!,
                hasDownload: false
            ))
        }

        await TestCase.run("私有发布记录没有访问权限时不会误报已是最新") {
            let checker = NexusUpdateChecker(transport: { _ in response(404, "{}") })
            do {
                _ = try await checker.check(currentVersion: "1.7.0")
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? NexusUpdateError, .accessRequired)
            }
        }

        await TestCase.run("只存在预发行标签时不会误报已是最新") {
            let checker = NexusUpdateChecker(transport: { _ in response(200, #"[{"name":"v2.0.0-beta"}]"#) })
            do {
                _ = try await checker.check(currentVersion: "1.7.0")
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? NexusUpdateError, .unavailable)
            }
        }
    }

    private static func editionTests() {
        TestCase.run("本地开发版只覆盖显示名称和渠道，正式版与内测版名称保持独立") {
            let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            let baseData = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
            guard let base = try PropertyListSerialization.propertyList(from: baseData, format: nil) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            let localData = try Data(contentsOf: root.appendingPathComponent("docs/distribution/local.plist"))
            let overlay = try PropertyListDecoder().decode([String: String].self, from: localData)
            let name = "Nexus（本地开发版）"
            TestCase.expectEqual(overlay, [
                "CFBundleName": name, "CFBundleDisplayName": name, "NexusEdition": "local"
            ])
            TestCase.expectNil(base["NexusEdition"])
            TestCase.expectEqual(base["CFBundleName"] as? String, "Nexus")
            TestCase.expectEqual(base["CFBundleDisplayName"] as? String, "Nexus")
            TestCase.expectEqual(base["CFBundleIdentifier"] as? String, NexusEdition.local.bundleIdentifier)
            TestCase.expectEqual(base["CFBundleExecutable"] as? String, "NotchUsage")

            let local = base.merging(overlay) { _, replacement in replacement }
            let edition = NexusEdition(bundleIdentifier: base["CFBundleIdentifier"] as? String)
            TestCase.expectEqual(edition.resolvedDisplayName(in: base), "Nexus")
            TestCase.expectEqual(edition.resolvedDisplayName(in: local), name)
            TestCase.expectEqual(edition.applicationFileName, "Nexus.app")
            TestCase.expectEqual(NexusEdition.beta.displayName, "Nexus（内测版）")
            for key in ["CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion"] {
                let original = base[key] as? String
                TestCase.expectEqual(original?.isEmpty, false)
                TestCase.expectEqual(local[key] as? String, original)
            }
        }

        TestCase.run("本地包沿用原标识，内测包必须有独立标识，混用包名或渠道时拒绝启动") {
            let local = NexusEdition.local
            let beta = NexusEdition.beta
            TestCase.expectEqual(NexusEdition(bundleIdentifier: nil), .local)
            TestCase.expectEqual(local.acceptsBundle(identifier: local.bundleIdentifier, marker: nil, fileName: "Nexus.app"), true)
            TestCase.expectEqual(local.acceptsBundle(identifier: local.bundleIdentifier, marker: "beta", fileName: "Nexus.app"), false)
            TestCase.expectEqual(local.acceptsBundle(identifier: local.bundleIdentifier, marker: nil, fileName: beta.applicationFileName), false)
            TestCase.expectEqual(beta.acceptsBundle(identifier: beta.bundleIdentifier, marker: "beta", fileName: "Nexus.app"), false)
            for edition in [local, beta] {
                let path = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("docs/distribution/\(edition.rawValue).plist")
                let data = try Data(contentsOf: path)
                let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
                let id = info?["CFBundleIdentifier"] ?? local.bundleIdentifier
                TestCase.expectEqual(NexusEdition(bundleIdentifier: id), edition)
                TestCase.expectEqual(info?["CFBundleName"], edition.displayName)
                TestCase.expectEqual(info?["CFBundleDisplayName"], edition.displayName)
                TestCase.expectEqual(info?["NexusEdition"], edition.rawValue)
                TestCase.expectEqual(edition.acceptsBundle(identifier: id, marker: info?["NexusEdition"],
                                                           fileName: edition.applicationFileName), true)
                let targets = DuplicateInstanceResolver.processIdentifiersToTerminate(
                    bundleIdentifier: id, currentProcessIdentifier: 1, instances: [
                        ApplicationInstance(bundleIdentifier: id, processIdentifier: 1),
                        ApplicationInstance(bundleIdentifier: id, processIdentifier: 2),
                        ApplicationInstance(bundleIdentifier: edition == .beta ? local.bundleIdentifier : beta.bundleIdentifier,
                                            processIdentifier: 3)
                    ]
                )
                TestCase.expectEqual(targets, [2])
            }
            let original = PopupWorkspacePreferences.initialPreferences(for: .local)
            let fresh = PopupWorkspacePreferences.initialPreferences(for: .beta)
            TestCase.expectEqual(original, PopupWorkspacePreferences())
            TestCase.expectEqual(fresh.workspaceEntryMode, .floatingBall)
            TestCase.expectEqual(fresh.floatingBallPosition, FloatingBallAnchor.bottomLeft.position)
            TestCase.expectEqual(fresh.notionMeetingNotesShortcut == original.notionMeetingNotesShortcut, false)
            TestCase.expectEqual(fresh.notionNoteShortcut == original.notionNoteShortcut, false)
        }

        TestCase.run("内测版首次使用不读旧配置，更新后保留自己的设置，清除时不影响本地版") {
            let files = FileManager.default
            let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: root) }
            let local = FileCollectionDestinationStore(applicationSupportRoot: root, edition: .local)
            let beta = FileCollectionDestinationStore(applicationSupportRoot: root, edition: .beta)
            try local.select(.notion)
            TestCase.expectEqual(files.fileExists(atPath: root.appendingPathComponent("Nexus/collection-destination.json").path), true)
            let betaRoot = NexusEdition.beta.dataDirectory(in: root)
            try files.createSymbolicLink(at: betaRoot, withDestinationURL: NexusEdition.local.dataDirectory(in: root))
            do {
                try NexusEdition.beta.prepareDataDirectory(in: root)
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual((error as? CocoaError)?.code, .fileReadNoPermission)
            }
            try files.removeItem(at: betaRoot)
            try NexusEdition.beta.prepareDataDirectory(in: root)
            let before = try beta.load()
            TestCase.expectEqual(before, .disabled)
            try beta.select(.obsidian)
            try NexusEdition.beta.prepareDataDirectory(in: root)
            let reinstalled = try FileCollectionDestinationStore(applicationSupportRoot: root, edition: .beta).load()
            TestCase.expectEqual(reinstalled, .obsidian)
            try beta.disable()
            let preserved = try local.load()
            TestCase.expectEqual(preserved, .notion)
            let original = FileCollectionConfigurationStore(applicationSupportRoot: root, edition: .local)
            let second = FileCollectionConfigurationStore(applicationSupportRoot: root, edition: .beta)
            let config = CollectionConfiguration(apiURL: "https://example.org/fixture", folder: "原配置")
            try original.save(config)
            let fresh = try second.load()
            TestCase.expectNil(fresh)
            try second.save(CollectionConfiguration(apiURL: "https://example.org/beta", folder: nil))
            try second.clear()
            let retained = try original.load()
            TestCase.expectEqual(retained, config)
        }

        TestCase.run("在线更新只允许安装目录内的内测包，拒绝本地版和挂载卷") {
            let home = URL(fileURLWithPath: "/Users/fixture")
            let name = NexusEdition.beta.applicationFileName
            let beta = home.appendingPathComponent("Applications/\(name)")
            TestCase.expectEqual(NexusEdition.beta.allowsOnlineUpdate(at: beta, home: home), true)
            TestCase.expectEqual(NexusEdition.local.allowsOnlineUpdate(at: beta, home: home), false)
            for path in ["/Applications/Nexus.app", "/Volumes/Beta/\(name)", "/Applications/Other/\(name)"] {
                TestCase.expectEqual(NexusEdition.beta.allowsOnlineUpdate(at: URL(fileURLWithPath: path), home: home), false)
            }
        }
    }

    private static func betaUpdateTests() async {
        let installed = NexusBetaVersion(tag: "v1.9.0-beta.9")!
        await TestCase.run("本地版在查询内测发布记录前即停止") {
            let checker = NexusUpdateChecker(edition: .local) { _ in throw URLError(.unsupportedURL) }
            do {
                _ = try await checker.checkBeta(current: installed)
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? NexusUpdateError, .localOnly)
            }
        }

        await TestCase.run("内测按数字比较同版本序号，过滤正式版、草稿和本地构建，校验下载与包身份") {
            let checker = NexusUpdateChecker(edition: .beta) { path in
                guard path == "releases?per_page=20&page=1" else { throw URLError(.unsupportedURL) }
                return response(200, """
                [
                  {"tag_name":"v9.0.0","draft":false,"prerelease":false,"assets":[]},
                  {"tag_name":"v9.0.0-beta.1","draft":true,"prerelease":true,"assets":[]},
                  {"tag_name":"v8.0.0-beta.1","draft":false,"prerelease":false,"assets":[]},
                  {"tag_name":"v8.0.0-local.1","draft":false,"prerelease":true,"assets":[]},
                  \(betaRelease("1.9.0-beta.10")),
                  \(betaRelease("1.9.0-beta.2"))
                ]
                """)
            }
            guard let update = try await checker.checkBeta(current: installed) else {
                throw NexusUpdateError.unavailable
            }
            TestCase.expectEqual(update.version.text, "1.9.0-beta.10")
            TestCase.expectEqual(update.page.absoluteString, "https://github.com/Lucas-Fong/Nexus/releases/tag/v1.9.0-beta.10")
            let current = try await checker.checkBeta(current: update.version)
            TestCase.expectNil(current)
            var info = [
                "CFBundleIdentifier": NexusEdition.beta.bundleIdentifier, "NexusEdition": "beta",
                "CFBundleDisplayName": NexusEdition.beta.displayName, "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "1.9.0", "NexusBetaRevision": "10"
            ]
            TestCase.expectEqual(update.acceptsReplacement(info: info, installed: installed), true)
            TestCase.expectEqual(update.acceptsReplacement(info: info, installed: update.version), false)
            info["NexusBetaRevision"] = "11"
            TestCase.expectEqual(update.acceptsReplacement(info: info, installed: installed), false)
            info["NexusBetaRevision"] = "10"
            info["CFBundleIdentifier"] = NexusEdition.local.bundleIdentifier
            TestCase.expectEqual(update.acceptsReplacement(info: info, installed: installed), false)

            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            try Data("abc".utf8).write(to: file)
            try update.verifyDiskImage(at: file)
            try Data("abd".utf8).write(to: file)
            do {
                try update.verifyDiskImage(at: file)
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? NexusUpdateError, .invalidPackage)
            }
        }

        await TestCase.run("内测跨页选取新版，正式版、非法序号和其他渠道均不参与比较") {
            for tag in ["v1.0.0", "v1.0.0-beta.0", "v1.0.0-beta.01", "v1.0.0-beta.+1", "v1.0.0-beta.3-local", "v1.0.0-rc.1"] {
                TestCase.expectNil(NexusBetaVersion(tag: tag))
            }
            let checker = NexusUpdateChecker(edition: .beta) { path in
                if path == "releases?per_page=20&page=1" {
                    let list = Array(repeating: betaRelease("1.9.0-beta.11"), count: 20)
                    return response(200, "[" + list.joined(separator: ",") + "]")
                }
                guard path == "releases?per_page=20&page=2" else { throw URLError(.unsupportedURL) }
                return response(200, "[\(betaRelease("1.10.0-beta.1"))]")
            }
            let latest = try await checker.checkBeta(current: installed)
            TestCase.expectEqual(latest?.version.text, "1.10.0-beta.1")
        }

        await TestCase.run("无内测发布正常返回，无权限或只有错误安装包时明确报错") {
            let empty = NexusUpdateChecker(edition: .beta) { _ in response(200, "[]") }
            let latest = try await empty.checkBeta(current: installed)
            TestCase.expectNil(latest)
            let invalid = betaRelease("1.9.0-beta.12").replacingOccurrences(of: "Nexus-", with: "Nexus-local-")
            for (code, body, expected) in [(404, "{}", NexusUpdateError.accessRequired),
                                           (200, "[\(invalid)]", .invalidPackage), (500, "{}", .unavailable)] {
                let checker = NexusUpdateChecker(edition: .beta) { _ in response(code, body) }
                do {
                    _ = try await checker.checkBeta(current: installed)
                    TestCase.expectEqual(true, false)
                } catch {
                    TestCase.expectEqual(error as? NexusUpdateError, expected)
                }
            }
        }
    }

    private nonisolated static func betaRelease(_ version: String) -> String {
        """
        {"tag_name":"v\(version)","draft":false,"prerelease":true,
         "assets":[{"id":17,"name":"Nexus-\(version).dmg","state":"uploaded","size":3,
         "digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}]}
        """
    }

    private nonisolated static func response(_ statusCode: Int, _ body: String) -> (statusCode: Int, data: Data) {
        (statusCode, Data(body.utf8))
    }
}
