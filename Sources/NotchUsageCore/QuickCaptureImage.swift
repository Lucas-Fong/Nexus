import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct QuickCaptureImage: Identifiable, Sendable {
    public static let maximumBytes = 5 * 1_024 * 1_024

    public let id = UUID()
    public let data: Data
    public let filename: String
    public let mimeType: String

    public init(contentsOf url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw ValidationError.unsupportedFormat }
        guard (values.fileSize ?? 0) <= Self.maximumBytes else { throw ValidationError.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try self.init(data: file.read(upToCount: Self.maximumBytes + 1) ?? Data())
    }

    public init(data: Data) throws {
        // Some macOS apps only place TIFF on the pasteboard. Convert that representation to PNG.
        guard data.count <= 64 * 1_024 * 1_024 else { throw ValidationError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let format = UTType(identifier as String),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0 else { throw ValidationError.unsupportedFormat }
        let bytes: Data
        let fileType: UTType
        switch format {
        case .png, .jpeg, .gif, .webP:
            bytes = data
            fileType = format
        case .tiff:
            let converted = NSMutableData()
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let output = CGImageDestinationCreateWithData(converted, UTType.png.identifier as CFString, 1, nil) else {
                throw ValidationError.unsupportedFormat
            }
            CGImageDestinationAddImage(output, image, nil)
            guard CGImageDestinationFinalize(output) else { throw ValidationError.unsupportedFormat }
            bytes = converted as Data
            fileType = .png
        default:
            throw ValidationError.unsupportedFormat
        }
        guard bytes.count <= Self.maximumBytes else { throw ValidationError.tooLarge }
        guard let fileExtension = fileType.preferredFilenameExtension,
              let mimeType = fileType.preferredMIMEType else { throw ValidationError.unsupportedFormat }
        self.data = bytes
        self.filename = "image.\(fileExtension)"
        self.mimeType = mimeType
    }

    public enum ValidationError: LocalizedError {
        case unsupportedFormat
        case tooLarge

        public var errorDescription: String? {
            switch self {
            case .unsupportedFormat: "请粘贴 PNG、JPEG、GIF、WebP 或 TIFF 图片。"
            case .tooLarge: "单张图片最多 5 MB。"
            }
        }
    }
}
