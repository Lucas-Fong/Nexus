import Foundation
import ImageIO
import Vision

public enum ImageTextRecognitionError: Error, Equatable, Sendable {
    case unreadableImage
}

public struct ImageTextRecognizer: Sendable {
    private static let preferredLanguages = ["zh-Hans", "en-US"]

    public init() {}

    public func recognizeText(in imageData: Data) throws -> String {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageTextRecognitionError.unreadableImage
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawOrientation = properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        if let supportedLanguages = try? request.supportedRecognitionLanguages() {
            let languages = Self.preferredLanguages.filter(supportedLanguages.contains)
            if !languages.isEmpty {
                request.recognitionLanguages = languages
            }
        }

        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        try handler.perform([request])

        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}
