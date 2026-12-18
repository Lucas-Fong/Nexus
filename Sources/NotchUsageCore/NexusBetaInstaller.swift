import CryptoKit
import Darwin
import Foundation
import Security

extension NexusBetaUpdate {
    public func verifyDiskImage(at url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == size else {
            throw NexusUpdateError.invalidPackage
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw NexusUpdateError.invalidPackage
        }
    }
}

public enum NexusBetaInstaller {
    /// Only the running beta can replace itself. The release cannot supply a destination.
    public static func install(
        _ update: NexusBetaUpdate,
        relaunch: @MainActor @Sendable (URL) async throws -> Void
    ) async throws {
        let files = FileManager.default
        let app = Bundle.main.bundleURL
        guard NexusEdition.current == .beta else { throw NexusUpdateError.localOnly }
        guard let installed = NexusBetaVersion(info: Bundle.main.infoDictionary ?? [:]),
              update.version > installed else { throw NexusUpdateError.invalidVersion }
        let parent = app.deletingLastPathComponent()
        guard NexusEdition.beta.allowsOnlineUpdate(at: app, home: files.homeDirectoryForCurrentUser),
              app.resolvingSymlinksInPath().path == app.path,
              files.isWritableFile(atPath: parent.path),
              let original = try? identity(of: app, version: installed) else {
            throw NexusUpdateError.installLocation
        }

        let temporary = files.temporaryDirectory.appendingPathComponent("Nexus-Beta-\(UUID())", isDirectory: true)
        try files.createDirectory(at: temporary, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let image = temporary.appendingPathComponent(update.version.diskImageName)
        defer {
            try? files.removeItem(at: image)
            // Never recursively delete a mount point after a failed detach.
            _ = rmdir(temporary.path)
        }
        do {
            try await GitHubNexusUpdates.download(update, to: image)
        } catch {
            throw NexusUpdateError.downloadFailed
        }
        try update.verifyDiskImage(at: image)

        // Copy onto the destination volume before exchanging the two directories atomically.
        let staging = parent.appendingPathComponent(".Nexus-Beta-\(UUID())", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var preserveBackup = false
        defer { if !preserveBackup { try? files.removeItem(at: staging) } }
        let replacement = staging.appendingPathComponent(NexusEdition.beta.applicationFileName, isDirectory: true)
        try extract(image: image, to: replacement)
        guard update.acceptsReplacement(info: try metadata(at: replacement), installed: installed) else {
            throw NexusUpdateError.invalidPackage
        }
        try validateSignature(at: replacement, matching: app)
        let candidate = try identity(of: replacement, version: update.version)
        try Task.checkCancellation()
        // A manual upgrade or another installer may have won the race during download.
        guard try identity(of: app, version: installed) == original,
              renamex_np(replacement.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
            throw NexusUpdateError.installFailed
        }
        // Avoid deleting an unrelated app if the destination changed during the exchange.
        guard (try? identity(of: replacement, version: installed)) == original else {
            preserveBackup = true
            throw NexusUpdateError.installFailed
        }
        do {
            try await relaunch(app)
        } catch {
            guard (try? identity(of: app, version: update.version)) == candidate,
                  (try? identity(of: replacement, version: installed)) == original,
                  renamex_np(replacement.path, app.path, UInt32(RENAME_SWAP)) == 0 else {
                preserveBackup = true
                throw NexusUpdateError.installFailed
            }
            throw NexusUpdateError.restartFailed
        }
    }

    private static func metadata(at app: URL) throws -> [String: Any] {
        let url = app.appendingPathComponent("Contents/Info.plist")
        guard url.resolvingSymlinksInPath().path == url.path,
              let info = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: url), format: nil
              ) as? [String: Any] else { throw NexusUpdateError.invalidPackage }
        return info
    }

    private static func identity(of app: URL, version: NexusBetaVersion) throws -> ino_t {
        var info = stat()
        guard lstat(app.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              NexusBetaVersion(info: try metadata(at: app)) == version else {
            throw NexusUpdateError.installFailed
        }
        return info.st_ino
    }

    private static func extract(image: URL, to replacement: URL) throws {
        let mount = image.deletingLastPathComponent().appendingPathComponent("volume", isDirectory: true)
        try diskImage(["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path])
        defer {
            try? diskImage(["detach", mount.path])
            _ = rmdir(mount.path)
        }
        let source = mount.appendingPathComponent(NexusEdition.beta.applicationFileName, isDirectory: true)
        let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw NexusUpdateError.invalidPackage }
        try FileManager.default.copyItem(at: source, to: replacement)
    }

    private static func diskImage(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw NexusUpdateError.invalidPackage }
    }

    private static func validateSignature(at replacement: URL, matching installed: URL) throws {
        let flags = SecCSFlags()
        var current: SecStaticCode?
        var candidate: SecStaticCode?
        var signing: CFDictionary?
        guard SecStaticCodeCreateWithPath(installed as CFURL, flags, &current) == errSecSuccess,
              let current,
              SecCodeCopySigningInformation(current, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let information = signing as? [String: Any],
              SecStaticCodeCreateWithPath(replacement as CFURL, flags, &candidate) == errSecSuccess,
              let candidate else { throw NexusUpdateError.invalidPackage }

        // A certificate-signed installation must retain its designated requirement.
        // Ad-hoc builds have a content-specific requirement, so use the pinned GitHub
        // asset digest plus full code/resource validation for those builds.
        var requirement: SecRequirement?
        if information[kSecCodeInfoTeamIdentifier as String] != nil {
            guard SecCodeCopyDesignatedRequirement(current, flags, &requirement) == errSecSuccess,
                  requirement != nil else { throw NexusUpdateError.invalidPackage }
        }
        let checks = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(candidate, checks, requirement) == errSecSuccess else {
            throw NexusUpdateError.invalidPackage
        }
    }
}
