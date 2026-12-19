import AVFoundation

/// 用代码合成的铃铛声（不需要音频文件）
final class BellSound {
    private var players: [AVAudioPlayer] = []
    private let data: Data
    private let popData: Data
    private let sparkleData: Data

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        data = BellSound.makeWav()
        popData = BellSound.makePop()
        sparkleData = BellSound.makeSparkle()
    }

    /// 可爱的“啵”一声
    func pop(rate: Float = 1, volume: Float = 0.5) { play(popData, rate: rate, volume: volume) }
    /// 亮晶晶的叮铃声
    func sparkle(rate: Float = 1, volume: Float = 0.4) { play(sparkleData, rate: rate, volume: volume) }

    func ring(rate: Float = 1, volume: Float = 0.8) { play(data, rate: rate, volume: volume) }

    private func play(_ data: Data, rate: Float, volume: Float) {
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
        return wav(samples, sr: sr)
    }

    private static func makePop() -> Data {
        let sr = 44100, n = Int(Double(sr) * 0.18)
        var samples = [Int16](repeating: 0, count: n)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / Double(sr)
            let f = 380 + 900 * (1 - exp(-t / 0.03))
            phase += 2 * .pi * f / Double(sr)
            let env = min(1, t / 0.004) * exp(-t / 0.045)
            samples[i] = Int16(sin(phase) * env * 0.5 * 32767)
        }
        return wav(samples, sr: sr)
    }

    private static func makeSparkle() -> Data {
        let sr = 44100, n = Int(Double(sr) * 1.0)
        let notes: [Double] = [2093, 2637, 3136, 4186]
        var samples = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / Double(sr)
            var v = 0.0
            for (k, f) in notes.enumerated() {
                let t0 = t - Double(k) * 0.06
                if t0 > 0 { v += exp(-t0 / 0.25) * sin(2 * .pi * f * t0) * min(1, t0 / 0.002) }
            }
            samples[i] = Int16(max(-1, min(1, v * 0.22)) * 32767)
        }
        return wav(samples, sr: sr)
    }

    private static func wav(_ samples: [Int16], sr: Int) -> Data {
        let n = samples.count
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
