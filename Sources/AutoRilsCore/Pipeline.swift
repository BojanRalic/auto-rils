import Foundation

public enum Pipeline {
    /// Files whose speech drives the reel: the camera clips, or the voice recordings.
    public static func speechFiles(_ assets: [MediaAsset], _ p: ReelProject) -> [MediaAsset] {
        let on = assets.filter { p.isOn($0) }
        let cam = on.filter { $0.role == .kamera && $0.kind == .video && $0.hasAudio }
        return cam.isEmpty ? on.filter { $0.role == .glas } : cam
    }

    public static func needsTranscript(_ assets: [MediaAsset], _ p: ReelProject) -> Bool {
        let f = speechFiles(assets, p)
        return !f.isEmpty && (p.words == nil || p.transcribedFiles != f.map(\.url.lastPathComponent))
    }

    static func microphones(_ assets: [MediaAsset], _ p: ReelProject) -> [MediaAsset] { assets.filter { p.isOn($0) && $0.role == .glas } }

    /// Three takes on the same material: A as chosen, B faster with another opening, C with a third opening.
    public static func variants(_ assets: [MediaAsset], _ p: ReelProject, progress: @escaping (String, Double) -> Void) throws -> [ReelBuilder.Result] {
        try ["A", "B", "C"].enumerated().map { i, l in try make(assets, p, variant: i, letter: l) { t, v in progress("Verzija \(l): \(t)", (Double(i) + v) / 3) } }
    }

    public static func transcribe(_ assets: [MediaAsset], _ p: inout ReelProject, progress: @escaping (String) -> Void) async throws {
        let f = speechFiles(assets, p)
        let mics = microphones(assets, p)
        p.words = try await Transcriber.transcribe(f.map { a in (a.url.lastPathComponent, { try SpeechSound.load(a, microphones: mics).pcm }) }, settings: p.settings, progress: progress)
        p.transcribedFiles = f.map(\.url.lastPathComponent)
        try p.save()
    }

    public static func make(_ assets: [MediaAsset], _ p: ReelProject, variant: Int = 0, letter: String = "", progress: @escaping (String, Double) -> Void) throws -> ReelBuilder.Result {
        progress("Merim zvuk", 0)
        var loud: [String: Double] = [:], quiet: [[ClosedRange<Double>]] = []
        var sounds: [(asset: MediaAsset, offset: Double)] = []
        let mics = microphones(assets, p)
        for a in speechFiles(assets, p) {
            let x = try SpeechSound.load(a, microphones: mics)
            loud[x.asset.id] = AudioAnalysis.loudness(x.pcm, rate: 16000)
            if x.asset.id != a.id { loud[a.id] = AudioAnalysis.loudness(try AudioAnalysis.loadMono(a.url, rate: 16000), rate: 16000) }
            quiet.append(AudioAnalysis.silences(x.pcm, rate: 16000)); sounds.append((x.asset, x.offset))
        }
        var beats: Beats?
        if let m = assets.first(where: { p.isOn($0) && $0.role == .muzika }) {
            progress("Tražim ritam", 0)
            let pcm = try AudioAnalysis.loadMono(m.url, rate: 22050)
            loud[m.id] = AudioAnalysis.loudness(pcm, rate: 22050)
            beats = AudioAnalysis.beats(pcm, rate: 22050)
        }
        let plan = try Planner.plan(assets: assets, project: p, silences: quiet, beats: beats, sounds: sounds,
                                    recent: p.settings.avoidRecent ? Set(History.recent(besides: p.folder).keys) : [], variant: variant)
        // The photos were resized for FilmCraft, so their scale is worked out from the resized picture.
        let fixed = shrink(plan)
        var r = try ReelBuilder.build(plan: fixed, project: p, assets: assets, loudness: loud, letter: letter, progress: progress)
        r.variant = variant
        if variant == 0 || !p.pins.isEmpty { History.record(p.folder, plan.shots.map(\.asset) + plan.inserts.map(\.asset)) }
        return r
    }

    static func shrink(_ plan: ReelPlan) -> ReelPlan {
        var r = plan
        func f(_ a: MediaAsset) -> MediaAsset {
            guard a.kind == .photo, a.role != .logo, max(a.width, a.height) > Double(ReelBuilder.photoSide) else { return a }
            var b = a; let k = Double(ReelBuilder.photoSide) / max(a.width, a.height)
            b.width = (a.width * k).rounded(); b.height = (a.height * k).rounded(); return b
        }
        for i in r.shots.indices { r.shots[i].asset = f(r.shots[i].asset) }
        for i in r.inserts.indices { r.inserts[i].asset = f(r.inserts[i].asset) }
        r.cardAsset = r.cardAsset.map(f)
        return r
    }
}
