import AVFoundation
import Foundation

enum DouyinCloudAudio {
    static let sampleRate = 16_000
    private static let headerBytes = 44
    private static let bytesPerSample = 2

    static func wave(from audioURL: URL) async throws -> Data {
        let asset = AVURLAsset(url: audioURL)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw DouyinVideoProcessingError.missingAudio
        }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { throw DouyinVideoProcessingError.unreadableVideo }
        reader.add(output)
        guard reader.startReading() else { throw DouyinVideoProcessingError.unreadableVideo }
        defer { if reader.status == .reading { reader.cancelReading() } }

        var pcm = Data()
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let buffer = sample.dataBuffer else { throw DouyinVideoProcessingError.unreadableVideo }
            let length = CMBlockBufferGetDataLength(buffer)
            guard length > 0 else { continue }
            guard pcm.count + length + headerBytes <= DouyinCloudSpeechClient.audioByteLimit else {
                throw DouyinCloudSpeechError.unsupportedAudio
            }
            let offset = pcm.count
            pcm.count += length
            let status = pcm.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: length, destination: bytes.baseAddress!.advanced(by: offset))
            }
            guard status == noErr else { throw DouyinVideoProcessingError.unreadableVideo }
        }
        guard reader.status == .completed, !pcm.isEmpty else { throw DouyinVideoProcessingError.unreadableVideo }

        return waveFile(pcm)
    }

    static func sampleRanges(in wave: Data, targetClipSeconds: Int) throws -> [Range<Int>] {
        let pcmByteCount = wave.count - headerBytes
        guard pcmByteCount > 0, pcmByteCount.isMultiple(of: bytesPerSample),
              Data(wave.prefix(headerBytes)) == waveHeader(pcmByteCount: pcmByteCount) else {
            throw DouyinVideoProcessingError.unreadableVideo
        }
        let sampleCount = pcmByteCount / bytesPerSample
        let targetSamples = targetClipSeconds * sampleRate
        let clipCount = (sampleCount + targetSamples - 1) / targetSamples
        let cuts = wave.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            (1..<clipCount).map { index in
                let nominal = sampleCount * index / clipCount
                return quietCut(near: nominal, in: bytes)
            }
        }
        let boundaries = [0] + cuts + [sampleCount]
        return zip(boundaries, boundaries.dropFirst()).map { $0..<$1 }
    }

    static func wave(_ wave: Data, samples: Range<Int>) -> Data {
        let start = wave.startIndex + headerBytes + samples.lowerBound * bytesPerSample
        let end = wave.startIndex + headerBytes + samples.upperBound * bytesPerSample
        return waveFile(wave.subdata(in: start..<end))
    }

    private static func quietCut(near nominal: Int, in wave: UnsafeRawBufferPointer) -> Int {
        let halfWindow = sampleRate / 40
        func energy(at position: Int) -> Int {
            var total = 0
            for sample in (position - halfWindow)..<(position + halfWindow) {
                let sampleValue = wave.loadUnaligned(fromByteOffset: headerBytes + sample * bytesPerSample, as: Int16.self)
                total += abs(Int(Int16(littleEndian: sampleValue)))
            }
            return total
        }
        var best = nominal
        var quietest = energy(at: nominal)
        for position in stride(from: nominal - sampleRate, through: nominal + sampleRate, by: halfWindow * 2) {
            let candidate = energy(at: position)
            if candidate < quietest {
                quietest = candidate
                best = position
            }
        }
        return best
    }

    private static func waveFile(_ pcm: Data) -> Data {
        var wav = waveHeader(pcmByteCount: pcm.count)
        wav.append(pcm)
        return wav
    }

    private static func waveHeader(pcmByteCount: Int) -> Data {
        var wav = Data("RIFF".utf8)
        wav.appendLittleEndian(UInt32(pcmByteCount + 36))
        wav.append(Data("WAVEfmt ".utf8))
        wav.appendLittleEndian(UInt32(16))
        wav.appendLittleEndian(UInt16(1)) // Linear PCM
        wav.appendLittleEndian(UInt16(1)) // Mono
        wav.appendLittleEndian(UInt32(sampleRate))
        wav.appendLittleEndian(UInt32(sampleRate * bytesPerSample))
        wav.appendLittleEndian(UInt16(2))
        wav.appendLittleEndian(UInt16(16))
        wav.append(Data("data".utf8))
        wav.appendLittleEndian(UInt32(pcmByteCount))
        return wav
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
