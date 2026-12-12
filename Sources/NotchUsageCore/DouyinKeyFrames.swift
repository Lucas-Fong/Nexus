import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

@available(macOS 26, *)
enum DouyinKeyFrames {
    private struct Sample {
        let time: CMTime
        let image: CGImage
        let pixels: [UInt8]
        let detail: Double
    }

    private static let side = 32
    private static let rowsWithoutSubtitles = 27

    static func extract(from asset: AVAsset, duration: Double) async throws -> [DouyinVideoFrame] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        let count = max(4, Int(min(120, ceil(duration / 3.5))))
        var samples: [Sample] = []
        for index in 0..<count {
            try Task.checkCancellation()
            let seconds = duration * (Double(index) + 0.5) / Double(count)
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            guard let result = try? await generator.image(at: time),
                  let pixels = pixels(for: result.image) else { continue }
            samples.append(.init(
                time: result.actualTime, image: result.image, pixels: pixels,
                detail: detail(in: pixels)
            ))
        }

        let sections = min(8, max(3, Int(ceil(min(duration, 160) / 18))))
        var indicesBySection = [[Int]](repeating: [], count: sections)
        for index in samples.indices {
            let position = samples[index].time.seconds / duration
            guard position.isFinite else { continue }
            let section = min(sections - 1, max(0, Int(position * Double(sections))))
            indicesBySection[section].append(index)
        }

        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = false
        textRequest.minimumTextHeight = 0.013
        if let supported = try? textRequest.supportedRecognitionLanguages() {
            let languages = ["zh-Hans", "en-US"].filter(supported.contains)
            if !languages.isEmpty { textRequest.recognitionLanguages = languages }
        }
        let featureRequest = VNGenerateImageFeaturePrintRequest()
        featureRequest.revision = VNGenerateImageFeaturePrintRequestRevision2
        var selected: [(sample: Sample, feature: VNFeaturePrintObservation?)] = []
        for (section, indices) in indicesBySection.enumerated() {
            try Task.checkCancellation()
            let midpoint = duration * (Double(section) + 0.5) / Double(sections)
            let ranked = indices.map { index in
                let sample = samples[index]
                let centerDistance = abs(sample.time.seconds - midpoint) / (duration / Double(sections))
                let score = min(sample.detail / 13, 1.5) - transitionPenalty(at: index, in: samples) - 0.35 * centerDistance
                return (index: index, score: score)
            }.sorted { $0.score > $1.score }

            let candidates = ranked.filter { item in
                selected.allSatisfy { imageDistance($0.sample.pixels, samples[item.index].pixels) > 3.2 }
            }
            let selectedFeatures = selected.compactMap(\.feature)
            var best: (sample: Sample, feature: VNFeaturePrintObservation?, score: Double)?
            var considered = 0
            for item in candidates {
                try Task.checkCancellation()
                let sample = samples[item.index]
                let feature = composition(of: sample.image, request: featureRequest)
                if matches(feature, selected: selectedFeatures) { continue }
                let score = item.score + textScore(for: sample.image, request: textRequest)
                if score > (best?.score ?? -.infinity) { best = (sample, feature, score) }
                considered += 1
                if considered == 6 { break }
            }
            if let best { selected.append((best.sample, best.feature)) }
        }

        generator.maximumSize = CGSize(width: 1920, height: 1920)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var frames: [DouyinVideoFrame] = []
        for (sample, _) in selected {
            try Task.checkCancellation()
            let original = try? await generator.image(at: sample.time)
            let data = NSMutableData()
            guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(
                target, original?.image ?? sample.image,
                [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
            )
            guard CGImageDestinationFinalize(target) else { continue }
            frames.append(.init(seconds: original?.actualTime.seconds ?? sample.time.seconds, jpeg: data as Data))
        }
        return frames
    }

    private static func pixels(for image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drewImage = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drewImage ? pixels : nil
    }

    private static func detail(in pixels: [UInt8]) -> Double {
        let count = (rowsWithoutSubtitles - 1) * (side - 1)
        var total = 0
        for row in 0..<(rowsWithoutSubtitles - 1) {
            for column in 0..<(side - 1) {
                let pixel = (row * side + column) * 4
                let value = luminance(pixels, at: pixel)
                total += abs(value - luminance(pixels, at: pixel + 4))
                total += abs(value - luminance(pixels, at: pixel + side * 4))
            }
        }
        return Double(total) / Double(count * 2)
    }

    private static func luminance(_ pixels: [UInt8], at index: Int) -> Int {
        (Int(pixels[index]) * 3 + Int(pixels[index + 1]) * 6 + Int(pixels[index + 2])) / 10
    }

    private static func imageDistance(_ first: [UInt8], _ second: [UInt8]) -> Double {
        let pixelCount = side * rowsWithoutSubtitles
        var total = 0
        for index in stride(from: 0, to: pixelCount * 4, by: 4) {
            total += abs(Int(first[index]) - Int(second[index]))
            total += abs(Int(first[index + 1]) - Int(second[index + 1]))
            total += abs(Int(first[index + 2]) - Int(second[index + 2]))
        }
        return Double(total) / Double(pixelCount * 3)
    }

    private static func transitionPenalty(at index: Int, in samples: [Sample]) -> Double {
        let sample = samples[index]
        let neighbors = [index - 1, index + 1].filter(samples.indices.contains)
        let distance = neighbors.map { imageDistance(sample.pixels, samples[$0].pixels) }.min() ?? 0
        return min(0.48, max(0, (distance - 8) / 28))
    }

    private static func composition(
        of image: CGImage, request: VNGenerateImageFeaturePrintRequest
    ) -> VNFeaturePrintObservation? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height * 27 / 32)
        let handler = VNImageRequestHandler(cgImage: image.cropping(to: bounds) ?? image, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        return request.results?.first
    }

    private static func matches(_ feature: VNFeaturePrintObservation?, selected: [VNFeaturePrintObservation]) -> Bool {
        guard let feature else { return false }
        return selected.contains { previous in
            var distance: Float = 0
            guard (try? feature.computeDistance(&distance, to: previous)) != nil else { return false }
            return distance < 0.58
        }
    }

    private static func textScore(for image: CGImage, request: VNRecognizeTextRequest) -> Double {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return 0 }
        var annotationScore = 0.0
        var subtitle = ""
        for observation in request.results ?? [] {
            guard let text = observation.topCandidates(1).first, text.confidence >= 0.45 else { continue }
            if observation.boundingBox.midY >= 0.185 {
                if text.string.count >= 3 { annotationScore += 0.15 }
            } else {
                subtitle += text.string
            }
        }
        let signals = ["方法", "动作", "姿势", "步骤", "保持", "重复", "开始", "对比", "区别",
                       "收缩", "发力", "训练", "秒", "公斤", "原理", "关键", "总结"]
        let matched = signals.filter { subtitle.contains($0) }.count
        let hasQuantity = subtitle.range(of: #"[0-9]+\s*(秒|次|组|度|公斤|%)"#, options: .regularExpression) != nil
        let isPromotion = ["点赞", "关注", "评论区", "订阅"].contains { subtitle.contains($0) }
        return min(annotationScore, 0.65) + min(Double(matched) * 0.16, 0.48)
            + (hasQuantity ? 0.4 : 0) - (isPromotion ? 0.35 : 0)
    }
}
