import Foundation

public enum WAVEncoder {
    public static func encodePCM16Mono(samples: [Int16], sampleRate: Int = 16_000) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count * MemoryLayout<Int16>.size)
        let chunkSize = 36 + dataSize

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        appendLittleEndian(chunkSize, to: &data)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLittleEndian(UInt32(16), to: &data)
        appendLittleEndian(UInt16(1), to: &data) // PCM
        appendLittleEndian(numChannels, to: &data)
        appendLittleEndian(UInt32(sampleRate), to: &data)
        appendLittleEndian(byteRate, to: &data)
        appendLittleEndian(blockAlign, to: &data)
        appendLittleEndian(bitsPerSample, to: &data)
        data.append(contentsOf: "data".utf8)
        appendLittleEndian(dataSize, to: &data)

        samples.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress, !buffer.isEmpty {
                var littleSamples = [Int16](repeating: 0, count: buffer.count)
                for idx in 0..<buffer.count {
                    littleSamples[idx] = base[idx].littleEndian
                }
                littleSamples.withUnsafeBytes { rawBytes in
                    data.append(contentsOf: rawBytes)
                }
            }
        }
        return data
    }

    public static func encodeFloatMono(samples: [Float], sampleRate: Int = 16_000) -> Data {
        var pcm16 = [Int16](repeating: 0, count: samples.count)
        for idx in 0..<samples.count {
            let clamped = min(max(samples[idx], -1.0), 1.0)
            pcm16[idx] = Int16((clamped * Float(Int16.max)).rounded())
        }
        return encodePCM16Mono(samples: pcm16, sampleRate: sampleRate)
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { raw in
            data.append(contentsOf: raw)
        }
    }
}
