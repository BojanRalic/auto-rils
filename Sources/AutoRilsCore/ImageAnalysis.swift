import Foundation
import CoreGraphics
import ImageIO
import Vision

enum ImageAnalysis {
    struct Pixels { var w: Int; var h: Int; var rgba: [UInt8] }

    static func pixels(_ img: CGImage, maxSide: Int = 320) -> Pixels? {
        let k = Double(maxSide) / Double(max(img.width, img.height))
        let w = max(8, Int(Double(img.width) * k)), h = max(8, Int(Double(img.height) * k))
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Pixels(w: w, h: h, rgba: buf)
    }

    static func stat(_ img: CGImage, time: Double, previous: [Double]?, wantEyes: Bool) -> (FrameStat, [Double])? {
        guard let p = pixels(img) else { return nil }
        let n = p.w * p.h
        var luma = [Double](repeating: 0, count: n)
        var sum = 0.0, clip = 0.0, satSum = 0.0, neutral = 0.0
        var nr = 0.0, ng = 0.0, nb = 0.0, nw = 0.0
        for i in 0..<n {
            let r = Double(p.rgba[i * 4]), g = Double(p.rgba[i * 4 + 1]), b = Double(p.rgba[i * 4 + 2])
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            luma[i] = y; sum += y
            if y > 250 { clip += 1 }
            let mx = max(r, g, b), mn = min(r, g, b)
            let s = mx > 0 ? (mx - mn) / mx : 0
            satSum += s
            // Near-grey, neither crushed nor blown: these pixels carry the colour cast of the light.
            if y > 45, y < 235, s < 0.30 {
                let w = (0.30 - s) / 0.30
                neutral += 1; nr += r * w; ng += g * w; nb += b * w; nw += w
            }
        }
        var lapSum = 0.0, lapSq = 0.0, lapN = 0.0
        for y in 1..<(p.h - 1) {
            for x in 1..<(p.w - 1) {
                let i = y * p.w + x
                let l = luma[i - 1] + luma[i + 1] + luma[i - p.w] + luma[i + p.w] - 4 * luma[i]
                lapSum += l; lapSq += l * l; lapN += 1
            }
        }
        let mean = lapSum / lapN
        var motion = 0.0
        if let prev = previous, prev.count == n { for i in 0..<n { motion += abs(prev[i] - luma[i]) }; motion /= Double(n) }

        var eyes: CGPoint?
        var focus = 0.5
        let handler = VNImageRequestHandler(cgImage: img)
        if wantEyes {
            let req = VNDetectFaceLandmarksRequest()
            try? handler.perform([req])
            if let f = req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
                let box = f.boundingBox
                let pts = [f.landmarks?.leftEye, f.landmarks?.rightEye].compactMap { $0 }.map { e -> CGPoint in
                    let s = e.normalizedPoints.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
                    return CGPoint(x: s.x / CGFloat(e.pointCount), y: s.y / CGFloat(e.pointCount))
                }
                let c = pts.isEmpty ? CGPoint(x: 0.5, y: 0.65)
                    : CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
                eyes = CGPoint(x: box.minX + c.x * box.width, y: 1 - (box.minY + c.y * box.height))
                focus = eyes!.x
            }
        }
        if eyes == nil, img.width > img.height {
            let req = VNGenerateAttentionBasedSaliencyImageRequest()
            try? handler.perform([req])
            if let o = req.results?.first?.salientObjects?.max(by: { $0.confidence < $1.confidence }) { focus = o.boundingBox.midX }
        }
        let ok = nw > 0 && nr > 0 && ng > 0 && nb > 0
        return (FrameStat(time: time, luma: sum / Double(n), clipped: clip / Double(n),
                          sharpness: lapSq / lapN - mean * mean, saturation: satSum / Double(n),
                          neutralShare: neutral / Double(n),
                          logRB: ok ? log(nr / nb) : 0, logG: ok ? log(ng / (nr * nb).squareRoot()) : 0,
                          eyes: eyes, focusX: focus, motion: motion), luma)
    }

    /// 64-bit difference hash, used to find the same picture saved twice.
    static func hash(_ img: CGImage) -> UInt64 {
        var buf = [UInt8](repeating: 0, count: 72)
        guard let ctx = CGContext(data: &buf, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 9, height: 8))
        var h: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 { h = h << 1 | (buf[y * 9 + x] > buf[y * 9 + x + 1] ? 1 : 0) } }
        return h
    }

    static func loadUpright(_ url: URL, maxSide: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary)
    }

    static func writeJPEG(_ img: CGImage, to url: URL) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }
}

public struct ColorFix: Equatable {
    public var temperature = 0.0, tint = 0.0, exposure = 0.0
    public var isIdentity: Bool { temperature == 0 && tint == 0 && exposure == 0 }
}

public enum ColorPlanner {
    // Measured on FilmCraft 0.20.1 with a mid-grey card: ln(R/B) moves 0.00333 per temperature unit,
    // ln(G/sqrt(RB)) moves -0.00152 per tint unit, one stop of exposure moves mid grey by about 44 levels.
    static let perTemperature = 0.00333, perTint = -0.00152, perStop = 44.0

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted(); return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// Gentle on purpose: a sunset or neon light has to stay a sunset or neon light.
    public static func fix(for a: MediaAsset, groupLuma: Double, whiteBalance: Bool, exposure: Bool) -> ColorFix {
        var f = ColorFix()
        guard !a.stats.isEmpty else { return f }
        let rb = median(a.stats.map(\.logRB)), g = median(a.stats.map(\.logG))
        let sat = median(a.stats.map(\.saturation)), neutral = median(a.stats.map(\.neutralShare))
        if whiteBalance {
            var k = 0.6 * min(1, neutral / 0.15)
            if sat > 0.45 || neutral < 0.05 { k *= 0.3 }
            if abs(rb) > 0.03 { f.temperature = (max(-30, min(30, -rb / perTemperature * k))).rounded() }
            if abs(g) > 0.02 { f.tint = (max(-15, min(15, -g / perTint * k * 0.5))).rounded() }
        }
        let l = median(a.stats.map(\.luma))
        if exposure, l > 45 { // night footage stays dark
            let ev = max(-0.4, min(0.4, (groupLuma - l) / perStop * 0.5))
            f.exposure = abs(ev) < 0.05 ? 0 : (ev * 100).rounded() / 100
        }
        return f
    }
    public static func groupLuma(_ assets: [MediaAsset]) -> Double {
        let v = assets.filter { !$0.stats.isEmpty }.map { median($0.stats.map(\.luma)) }.filter { $0 > 45 }
        return v.isEmpty ? 115 : max(95, min(140, median(v)))
    }
}
