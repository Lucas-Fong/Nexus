import AppKit
import Foundation
import NotchUsageCore

/// A deliberate, opt-in release check for Nexus's own collection pipeline. It is not reachable
/// from the menu-bar UI; `--collection-qa` is used only while validating a release against the
/// configured collection database.
@MainActor
final class CollectionQualityAssuranceRunner {
    private typealias Candidate = CollectionQACandidate

    private enum AttemptResult {
        case passed
        case retryable
        case failed
    }

    private let configurationStore = FileNotionCollectionConfigurationStore()
    private let picGoConfigurationStore = FilePicGoCollectionConfigurationStore()
    private let runtimeConfigurationStore = PicGoRuntimeConfigurationStore()
    private let webCaptureSession = WebCaptureSession()
    private let maximumAttemptsPerCandidate = 2
    private let progressURL = NexusEdition.current.dataDirectory(
        in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    ).appendingPathComponent("collection-qa-progress.json")

    private let campaign = CollectionQACampaign.resolve(
        environmentValue: ProcessInfo.processInfo.environment["NEXUS_QA_CAMPAIGN"]
    )
    private var candidates: [Candidate] { campaign.candidates }
    private var passedCandidates: [String] = []
    private var attemptedCandidates: [String] = []
    private var failedCandidates: [String] = []
    private var failureStages: [String: String] = [:]

    private var targetSuccessCount: Int {
        let requested = Int(ProcessInfo.processInfo.environment["NEXUS_QA_TARGET"] ?? "") ?? 10
        return min(max(requested, 1), candidates.count)
    }

    private var candidateStartIndex: Int {
        let requested = Int(ProcessInfo.processInfo.environment["NEXUS_QA_START_INDEX"] ?? "") ?? 0
        return min(max(requested, 0), candidates.count)
    }

    func run() async -> Bool {
        passedCandidates = []
        attemptedCandidates = []
        failedCandidates = []
        failureStages = [:]
        guard let configuration = try? configurationStore.load(), configuration.isReady else {
            report("configuration_unavailable")
            return false
        }

        let writer = NotionPageWriter(configuration: configuration)

        for candidate in candidates.dropFirst(candidateStartIndex) where passedCandidates.count < targetSuccessCount {
            attemptedCandidates.append(candidate.name)
            let result = await verify(candidate, writer: writer)
            if result == .passed {
                passedCandidates.append(candidate.name)
                report("passed \(passedCandidates.count)/\(targetSuccessCount) \(candidate.name)")
            } else {
                failedCandidates.append(candidate.name)
                report("failed \(candidate.name)")
            }
        }

        let completed = passedCandidates.count == targetSuccessCount
        report("finished \(passedCandidates.count)/\(targetSuccessCount) completed=\(completed)")
        return completed
    }

    private func verify(
        _ candidate: Candidate,
        writer: NotionPageWriter
    ) async -> AttemptResult {
        for attempt in 1...maximumAttemptsPerCandidate {
            guard !Task.isCancelled else { return .failed }
            report("running \(candidate.name) attempt=\(attempt)")
            do {
                let capturedArticle = try await webCaptureSession.capture(url: candidate.url)
                report("captured \(candidate.name) attempt=\(attempt)")
                let articleForWrite = try await prepareImages(in: capturedArticle)
                report("images_prepared \(candidate.name) attempt=\(attempt)")
                let receipt = try await writer.writeFullWithReceipt(articleForWrite)
                report("page_written \(candidate.name) attempt=\(attempt)")
                if try await writer.matchesSavedContent(pageID: receipt.pageID, article: articleForWrite) {
                    return .passed
                }

                // A page that does not exactly match the captured article never counts as a
                // successful collection. Archive this just-created test page before the bounded
                // retry, leaving the user's existing collection untouched.
                try? await writer.archivePage(pageID: receipt.pageID)
                report("mismatch \(candidate.name) attempt=\(attempt)")
            } catch {
                let stage = failureStage(for: error)
                failureStages[candidate.name] = stage
                report("attempt_failed \(candidate.name) attempt=\(attempt) stage=\(stage)")
            }
        }
        return .retryable
    }

    private func failureStage(for error: Error) -> String {
        if error is WebCaptureSessionError { return "capture" }
        if error is PicGoImageUploaderError { return "image_hosting" }
        if error is NotionPageWriterError { return "notion_write_or_verify" }
        return "unknown"
    }

    private func prepareImages(in article: WebArticle) async throws -> WebArticle {
        let canvasAssets = article.nodes.compactMap { node -> CanvasCaptureAsset? in
            guard case let .canvasPage(asset) = node else { return nil }
            return asset
        }
        defer { CanvasCaptureAsset.removeBatch(containing: canvasAssets) }
        let sourceImages = article.imageURLsForHosting
        guard !sourceImages.isEmpty || !canvasAssets.isEmpty else { return article }

        let picGo = try picGoConfigurationStore.load()
        guard picGo.isEnabled else {
            guard canvasAssets.isEmpty else { throw PicGoImageUploaderError.invalidConfiguration }
            return article
        }
        let runtimeConfigurationURL = try runtimeConfigurationStore.write(picGo.github)
        defer { try? runtimeConfigurationStore.clear() }
        let uploader = PicGoImageUploader(picGoConfigPath: runtimeConfigurationURL.path)
        let uploaded = if canvasAssets.isEmpty {
            try await uploader.upload(images: sourceImages, referrer: article.metadata.sourceURL)
        } else {
            try await uploader.upload(canvasAssets: canvasAssets)
        }
        let expectedURLs = canvasAssets.isEmpty ? sourceImages : canvasAssets.map(\.fileURL)
        guard expectedURLs.allSatisfy({ uploaded[$0] != nil }),
              let rewritten = article.replacingImageURLs(uploaded) else {
            throw PicGoImageUploaderError.invalidResponse
        }
        return rewritten
    }

    private func report(_ message: String) {
        print("NEXUS_QA \(message)")
        let payload: [String: Any] = [
            "updatedAt": ISO8601DateFormatter().string(from: .now),
            "status": message,
            "campaign": campaign.identifier,
            "passed": passedCandidates,
            "attempted": attemptedCandidates,
            "failed": failedCandidates,
            "failureStages": failureStages
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            return
        }
        let directory = progressURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try data.write(to: progressURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: progressURL.path)
        } catch {
            // This auxiliary progress marker is never allowed to change a collection result.
        }
    }
}
