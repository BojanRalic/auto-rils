import Foundation
import AVFoundation
import Accelerate

public struct Beats {
    public var times: [Double]        // seconds in the song
    public var downbeat: Int          // index of the first bar start (0...3)
    public var energy: [Double]       // 0...1 per beat
    public var bpm: Double
}

public enum AudioAnalysis {
    public static func loadMono(_ url: URL, rate: Double) throws -> [Float] {
        let file = AVURLAsset(url: url)
        guard let track = file.tracks(withMediaType: .audio).first else { throw RilsError("Fajl \(url.lastPathComponent) nema zvuk.") }
        let reader = try AVAssetReader(asset: file)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        reader.add(out)
        guard reader.startReading() else { throw RilsError("Ne mogu da pročitam zvuk iz \(url.lastPathComponent).") }
        var pcm: [Float] = []
        while let b = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(b) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            var part = [Float](repeating: 0, count: len / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: &part)
            pcm += part
        }
        if reader.status == .failed { throw RilsError("Zvuk u fajlu \(url.lastPathComponent) je oštećen.") }
        return pcm
    }

    public static func writeWav16k(_ pcm: [Float], to url: URL) throws {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: "RIFF".utf8); u32(36 + pcm.count * 2); d.append(contentsOf: "WAVEfmt ".utf8)
        u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        d.append(contentsOf: "data".utf8); u32(pcm.count * 2)
        let s = pcm.map { Int16(max(-1, min(1, $0)) * 32767).littleEndian }
        s.withUnsafeBytes { d.append(contentsOf: $0) }
        try d.write(to: url)
    }

    /// RMS level in dB per window.
    static func levels(_ x: [Float], window: Int) -> [Double] {
        stride(from: 0, to: max(0, x.count - window + 1), by: window).map { i in
            var r: Float = 0
            x.withUnsafeBufferPointer { vDSP_rmsqv($0.baseAddress! + i, 1, &r, vDSP_Length(window)) }
            return 20 * log10(Double(max(r, 1e-6)))
        }
    }

    /// Gated loudness, close to LUFS for speech and music. Quiet parts do not pull it down.
    public static func loudness(_ x: [Float], rate: Double) -> Double {
        let l = levels(x, window: Int(rate * 0.4)).filter { $0 > -60 }
        guard !l.isEmpty else { return -60 }
        func avg(_ v: [Double]) -> Double { 10 * log10(v.map { pow(10, $0 / 10) }.reduce(0, +) / Double(v.count)) }
        let gate = avg(l) - 10
        return avg(l.filter { $0 > gate })
    }

    /// Stretches of silence, found relative to the level of the speech itself.
    public static func silences(_ x: [Float], rate: Double, minimum: Double = 0.15) -> [ClosedRange<Double>] {
        let hop = 0.01, l = levels(x, window: Int(rate * hop))
        guard l.count > 20 else { return [] }
        let s = l.sorted()
        let floor = s[s.count / 20], speech = s[s.count * 9 / 10]
        let limit = max(speech - 32, min(floor + 8, speech - 16))
        var out: [ClosedRange<Double>] = [], from: Int?
        for i in 0...l.count {
            // One loud 10 ms click does not end a pause.
            let quiet = i < l.count && (l[i] < limit || (i > 0 && i + 1 < l.count && l[i - 1] < limit && l[i + 1] < limit))
            if quiet { if from == nil { from = i } }
            else if let f = from {
                if Double(i - f) * hop >= minimum { out.append(Double(f) * hop...Double(i) * hop) }
                from = nil
            }
        }
        return out
    }

    public static func beats(_ x: [Float], rate: Double) -> Beats? {
        let n = 1024, hop = 256
        guard x.count > n * 40, let fft = vDSP.FFT(log2n: 10, radix: .radix2, ofType: DSPSplitComplex.self) else { return nil }
        let frames = (x.count - n) / hop
        let fps = rate / Double(hop)
        let win = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: n, isHalfWindow: false)
        // 24 log-spaced bands from 40 Hz up.
        let edges = (0...24).map { i in max(1, Int(40 * pow(min(rate / 2, 10000) / 40, Double(i) / 24) / rate * Double(n))) }
        var onset = [Double](repeating: 0, count: frames), low = onset, power = onset
        var prev = [Double](repeating: 0, count: 24)
        var re = [Float](repeating: 0, count: n / 2), im = re, mag = re, buf = [Float](repeating: 0, count: n)
        for f in 0..<frames {
            vDSP.multiply(x[(f * hop)..<(f * hop + n)], win, result: &buf)
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
                var sc = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                buf.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &sc, 1, vDSP_Length(n / 2)) }
                fft.forward(input: sc, output: &sc)
                vDSP.squareMagnitudes(sc, result: &mag)
            } }
            for b in 0..<24 {
                let a = edges[b], z = max(a + 1, edges[b + 1])
                let e = Double(mag[a..<min(z, n / 2)].reduce(0, +))
                let v = log(1 + e)
                let d = max(0, v - prev[b])
                if f > 0 { onset[f] += d; if b < 6 { low[f] += d } }
                prev[b] = v; power[f] += e
            }
        }
        // Remove the slow trend, then normalize.
        let r = Int(fps * 0.5)
        var cum = [0.0]; for v in onset { cum.append(cum.last! + v) }
        var o = (0..<frames).map { i -> Double in
            let a = max(0, i - r), z = min(frames, i + r); return max(0, onset[i] - (cum[z] - cum[a]) / Double(z - a))
        }
        let sd = (o.map { $0 * $0 }.reduce(0, +) / Double(frames)).squareRoot()
        guard sd > 1e-6 else { return nil }
        o = o.map { $0 / sd }

        // Tempo: autocorrelation weighted towards 110 BPM.
        func ac(_ lag: Int) -> Double { lag < frames ? (lag..<frames).reduce(0) { $0 + o[$1] * o[$1 - lag] } / Double(frames - lag) : 0 }
        var best = (score: -1.0, lag: 0)
        for lag in Int(fps * 60 / 190)...Int(fps * 60 / 60) {
            let bpm = 60 * fps / Double(lag)
            let s = (ac(lag) + 0.5 * ac(lag * 2)) * exp(-0.5 * pow(log2(bpm / 110) / 0.9, 2))
            if s > best.score { best = (s, lag) }
        }
        guard best.lag > 0 else { return nil }
        // Refine with a multiple of the period, then track beats with dynamic programming (Ellis 2007).
        let fine = stride(from: Double(best.lag) - 1, through: Double(best.lag) + 1, by: 0.05).max { a, b in
            ac(Int((a * 8).rounded())) < ac(Int((b * 8).rounded())) } ?? Double(best.lag)
        let period = fine
        var score = o, back = [Int](repeating: -1, count: frames)
        for i in 0..<frames {
            let a = i - Int(period * 2), z = i - Int(period / 2)
            guard z > 0 else { continue }
            var bs = -Double.infinity, bi = -1
            for j in max(0, a)...z {
                let s = score[j] - 100 * pow(log(Double(i - j) / period), 2)
                if s > bs { bs = s; bi = j }
            }
            if bi >= 0, bs > 0 { score[i] = o[i] + bs; back[i] = bi }
        }
        var i = (max(0, frames - Int(period * 1.5))..<frames).max { score[$0] < score[$1] } ?? 0
        var idx: [Int] = []
        while i >= 0 { idx.append(i); i = back[i] }
        idx.reverse()
        guard idx.count >= 8 else { return nil }
        let phase = (0..<4).max { a, b in
            func s(_ p: Int) -> Double { stride(from: p, to: idx.count, by: 4).reduce(0) { $0 + low[idx[$1]] } / Double((idx.count - p + 3) / 4) }
            return s(a) < s(b)
        } ?? 0
        // Energy over one bar around every beat, scaled between the quiet and the loud parts of the song.
        let e = idx.map { c -> Double in
            let a = max(0, c - Int(period * 2)), z = min(frames, c + Int(period * 2)); return 10 * log10(power[a..<z].reduce(0, +) / Double(z - a) + 1e-9)
        }
        let se = e.sorted(), lo = se[se.count / 10], hi = se[se.count * 9 / 10]
        // The window starts before its onset is loudest: shift to the window centre.
        let shift = Double(n) / 2 / rate
        return Beats(times: idx.map { Double($0) / fps + shift }, downbeat: phase,
                     energy: e.map { hi - lo < 1 ? 0.5 : max(0, min(1, ($0 - lo) / (hi - lo))) }, bpm: 60 * fps / period)
    }

    /// Bar start of the strongest stretch of the song that is `length` seconds long.
    public static func strongestStart(_ b: Beats, length: Double, songLength: Double) -> Double {
        let bars = stride(from: b.downbeat, to: b.times.count, by: 4).map { $0 }
        func score(_ i: Int) -> Double {
            let end = b.times[i] + length
            let r = b.times.indices[i...].prefix { b.times[$0] < end }
            guard !r.isEmpty else { return 0 }
            let mean = r.map { b.energy[$0] }.reduce(0, +) / Double(r.count)
            let rise = i >= 4 ? max(0, b.energy[i] - b.energy[i - 4]) : 0 // a chorus entry makes a good first second
            return mean + 0.3 * rise
        }
        let ok = bars.filter { b.times[$0] + length <= songLength }
        guard let best = ok.max(by: { score($0) < score($1) }) else { return b.times.first ?? 0 }
        return b.times[best]
    }
}
