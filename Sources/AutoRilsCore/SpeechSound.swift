import Foundation
import Accelerate

/// Sound of one speech file: its own, or a separate microphone lined up with the camera.
public struct SpeechSound {
    public var asset: MediaAsset      // the file that is heard
    public var offset: Double         // time in that file = time in the speech file + offset
    public var pcm: [Float]           // 16 kHz, on the clock of the speech file

    static let rate = 16000.0

    public static func load(_ a: MediaAsset, microphones: [MediaAsset]) throws -> SpeechSound {
        let own = try AudioAnalysis.loadMono(a.url, rate: rate)
        guard a.role == .kamera else { return SpeechSound(asset: a, offset: 0, pcm: own) }
        var best: (MediaAsset, Double, Double, [Float])?
        for m in microphones {
            let mic = try AudioAnalysis.loadMono(m.url, rate: rate)
            if let r = align(own, mic), r.score > 0.45, r.score > (best?.2 ?? 0) { best = (m, r.offset, r.score, mic) }
        }
        guard let (m, off, _, mic) = best else { return SpeechSound(asset: a, offset: 0, pcm: own) }
        let shift = Int((off * rate).rounded())
        return SpeechSound(asset: m, offset: off, pcm: own.indices.map { let j = $0 + shift; return mic.indices.contains(j) ? mic[j] : own[$0] })
    }

    /// The microphone has to cover the whole stretch, otherwise the camera is heard.
    func covers(_ from: Double, _ to: Double) -> Bool { from + offset >= 0 && to + offset <= asset.duration }

    /// Finds where `b` matches `a`: first on the loudness curve, then on the waveform itself.
    static func align(_ a: [Float], _ b: [Float]) -> (offset: Double, score: Double)? {
        let hop = 160
        func curve(_ x: [Float]) -> [Float] {
            let l = AudioAnalysis.levels(x, window: hop).map { Float(max(-60, $0)) }
            guard l.count > 100 else { return [] }
            let r = 50 // remove the slow level changes, microphones differ in gain
            var cum: [Float] = [0]; for v in l { cum.append(cum.last! + v) }
            return l.indices.map { let p = max(0, $0 - r), q = min(l.count, $0 + r); return l[$0] - (cum[q] - cum[p]) / Float(q - p) }
        }
        let x = curve(a), y = curve(b)
        guard !x.isEmpty, !y.isEmpty else { return nil }
        func squares(_ v: [Float]) -> [Double] { var c = [0.0]; for q in v { c.append(c.last! + Double(q * q)) }; return c }
        let sx = squares(x), sy = squares(y), least = max(100, min(x.count, y.count) / 2)
        var best = (lag: 0, score: 0.0)
        x.withUnsafeBufferPointer { px in y.withUnsafeBufferPointer { py in
            for lag in (least - x.count)...(y.count - least) {
                let i = max(0, -lag), n = min(x.count - i, y.count - i - lag)
                guard n >= least else { continue }
                var d: Float = 0
                vDSP_dotpr(px.baseAddress! + i, 1, py.baseAddress! + i + lag, 1, &d, vDSP_Length(n))
                let e = ((sx[i + n] - sx[i]) * (sy[i + lag + n] - sy[i + lag])).squareRoot()
                if e > 0, Double(d) / e > best.score { best = (lag, Double(d) / e) }
            }
        } }
        guard best.score > 0 else { return nil }
        // Ten seconds of waveform around the middle of the overlap give the exact sample.
        let rough = best.lag * hop, i0 = max(0, -rough) + 480, room = min(a.count - i0, b.count - i0 - rough - 480)
        var fine = (d: 0, v: Float(0))
        if room > 16000 {
            let n = min(160_000, room), i = i0 + (room - n) / 2
            a.withUnsafeBufferPointer { pa in b.withUnsafeBufferPointer { pb in
                for d in -480...480 where i + rough + d >= 0 && i + rough + d + n <= b.count {
                    var v: Float = 0
                    vDSP_dotpr(pa.baseAddress! + i, 1, pb.baseAddress! + i + rough + d, 1, &v, vDSP_Length(n))
                    if abs(v) > fine.v { fine = (d, abs(v)) }
                }
            } }
        }
        return (Double(rough + fine.d) / rate, best.score)
    }
}

/// Two quiet effects made here, so there is no licence to follow.
enum SoundEffects {
    static func file(_ name: String, in work: URL) throws -> URL {
        let dir = work.appendingPathComponent("zvuci"), out = dir.appendingPathComponent("\(name).wav")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var rng = Seeded(7), low: Float = 0, band: Float = 0
        let n = name == "prelaz" ? 7200 : 1600
        let x = (0..<n).map { i -> Float in
            let t = Float(i) / Float(n)
            guard name == "prelaz" else { return 0.25 * sin(2 * .pi * 620 * Float(i) / 16000) * exp(-9 * t) * min(1, t * 40) }
            // Filtered noise that rises and falls: a soft pass of air.
            let f = 0.06 + 0.22 * sin(.pi * t), noise = Float.random(in: -1...1, using: &rng)
            low += f * band; band += f * (noise - low - 0.9 * band)
            return 0.35 * band * pow(sin(.pi * t), 2)
        }
        try AudioAnalysis.writeWav16k(x, to: out)
        return out
    }
}
