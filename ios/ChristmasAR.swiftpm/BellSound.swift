import AVFoundation

/// 用代码合成的铃铛声（不需要音频文件）
final class BellSound {
    private var players: [AVAudioPlayer] = []
    private let data: Data

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        data = BellSound.makeWav()
    }

    func ring(rate: Float = 1, volume: Float = 0.8) {
        guard let p = try? AVAudioPlayer(data: data) else { return }
        p.enableRate = true
        p.rate = min(max(rate, 0.5), 2)
        p.volume = volume
        p.play()
        players.removeAll { !$0.isPlaying }
        players.append(p)
    }

    private static func makeWav() -> Data {
        let sr = 44100, seconds = 2.0, n = Int(Double(sr) * seconds)
        let f0 = 1046.5
        let partials: [(Double, Double, Double)] = [(1, 1, 1.6), (2.76, 0.5, 0.9), (5.4, 0.3, 0.5), (8.93, 0.18, 0.3)]
        var samples = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / Double(sr)
            var v = 0.0
            for (m, a, d) in partials { v += a * exp(-t / d) * sin(2 * .pi * f0 * m * t) }
            let attack = min(1, t / 0.003)
            samples[i] = Int16(max(-1, min(1, v * 0.35 * attack)) * 32767)
        }
        var d = Data()
        func u32(_ x: UInt32) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 4)) }
        func u16(_ x: UInt16) { var v = x.littleEndian; d.append(Data(bytes: &v, count: 2)) }
        let bytes = UInt32(n * 2)
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr * 2)); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}
