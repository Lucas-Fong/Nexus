import AVFoundation
import Foundation

enum DouyinCloudAudio {
    static func wave(from audioURL: URL) async throws -> Data {
        let asset = AVURLAsset(url: audioURL)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw DouyinVideoProcessingError.missingAudio
        }
        let reader = try AVAssetReader(asset: asset)
        let sampleRate: UInt32 = 16_000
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
            guard pcm.count + length + 44 <= DouyinCloudSpeechClient.audioByteLimit else {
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

        var wav = Data("RIFF".utf8)
        wav.appendLittleEndian(UInt32(pcm.count + 36))
        wav.append(Data("WAVEfmt ".utf8))
        wav.appendLittleEndian(UInt32(16))
        wav.appendLittleEndian(UInt16(1)) // Linear PCM
        wav.appendLittleEndian(UInt16(1)) // Mono
        wav.appendLittleEndian(sampleRate)
        wav.appendLittleEndian(sampleRate * 2)
        wav.appendLittleEndian(UInt16(2))
        wav.appendLittleEndian(UInt16(16))
        wav.append(Data("data".utf8))
        wav.appendLittleEndian(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var value = value.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
