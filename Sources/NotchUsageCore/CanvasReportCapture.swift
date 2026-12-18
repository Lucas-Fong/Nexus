import Foundation

/// The structural signal returned by a rendered Canvas/PDF reader. `pageCount` is intentionally
/// independent from the number of canvases currently in the DOM because readers often render
/// only the visible pages eagerly.
public struct CanvasReportDescriptor: Equatable, Sendable {
    public let pageCount: Int
    public let initiallyRenderedCanvasPageCount: Int
    public let hasScrollableViewer: Bool

    public init(
        pageCount: Int,
        initiallyRenderedCanvasPageCount: Int,
        hasScrollableViewer: Bool
    ) {
        self.pageCount = pageCount
        self.initiallyRenderedCanvasPageCount = initiallyRenderedCanvasPageCount
        self.hasScrollableViewer = hasScrollableViewer
    }
}

public enum CanvasReportCapturePolicy {
    public static let viewerContainerSelector = "#viewerContainer"
    public static let pageSelector = "#viewer > .page"
    public static let canvasSelector = "#viewer > .page > .canvasWrapper > canvas"
    public static let maximumPageCount = 200

    public static func isEligible(_ descriptor: CanvasReportDescriptor) -> Bool {
        descriptor.pageCount > 0 &&
            descriptor.pageCount <= maximumPageCount &&
            descriptor.initiallyRenderedCanvasPageCount > 0 &&
            descriptor.hasScrollableViewer
    }

    public static func pageNumbers(for descriptor: CanvasReportDescriptor) -> [Int] {
        guard isEligible(descriptor) else { return [] }
        return Array(1...descriptor.pageCount)
    }

    /// Some report readers never create their canvases in a zero-sized background WebKit view.
    /// Keep this deliberately narrow: ordinary link saving remains quiet, while the known
    /// report-viewer route gets a Nexus-owned layout host before its first navigation.
    public static func requiresLayoutHostBeforeLoading(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(),
              (host == "fxbaogao.com" || host.hasSuffix(".fxbaogao.com")) else {
            return false
        }
        return url.path == "/view" && URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .contains(where: { $0.name == "id" && !($0.value ?? "").isEmpty }) == true
    }
}

/// A single PNG created by the active Nexus WebKit report reader. The explicit allowed root is a
/// capability boundary: an arbitrary local file can never become a PicGo upload merely by being
/// wrapped in a `WebArticle` node.
public struct CanvasCaptureAsset: Equatable, Sendable {
    public let fileURL: URL
    public let pageNumber: Int
    private let allowedRoot: URL

    public init?(fileURL: URL, pageNumber: Int, allowedRoot: URL) {
        let root = allowedRoot.resolvingSymlinksInPath().standardizedFileURL
        let file = fileURL.resolvingSymlinksInPath().standardizedFileURL
        guard pageNumber > 0,
              file.isFileURL,
              file.pathExtension.lowercased() == "png",
              Self.isManagedBatchDirectory(root),
              file.path.hasPrefix(root.path + "/"),
              FileManager.default.fileExists(atPath: file.path) else {
            return nil
        }
        self.fileURL = file
        self.pageNumber = pageNumber
        self.allowedRoot = root
    }

    public static func makeBatchDirectory() throws -> URL {
        let parent = managedCaptureRoot()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let directory = parent.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }

    public static func removeBatch(at directory: URL) {
        let normalized = directory.resolvingSymlinksInPath().standardizedFileURL
        guard isManagedBatchDirectory(normalized) else { return }
        try? FileManager.default.removeItem(at: normalized)
    }

    public static func removeBatch(containing assets: [CanvasCaptureAsset]) {
        let roots = Set(assets.map(\.allowedRoot))
        guard roots.count == 1, let root = roots.first else { return }
        removeBatch(at: root)
    }

    private static func managedCaptureRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(NexusEdition.current.dataDirectoryName)-CanvasCapture", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
    }

    private static func isManagedBatchDirectory(_ directory: URL) -> Bool {
        directory.deletingLastPathComponent().standardizedFileURL == managedCaptureRoot()
    }
}
