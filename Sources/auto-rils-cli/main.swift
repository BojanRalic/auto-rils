// Developer tool: auto-rils-cli <folder> [profile] [key=value ...]
import Foundation
import AutoRilsCore

let args = Array(CommandLine.arguments.dropFirst())
guard let path = args.first else { print("auto-rils-cli <folder> [Srpski|Engleski] [tempo=brzo] [headline=...] [length=15] [level=umerena] [pause=0.6] [crop=0]"); exit(2) }
let folder = URL(fileURLWithPath: path)
let profiles = Profile.defaults
let profile = profiles.first { args.dropFirst().contains($0.name) } ?? profiles[0]
var p = ReelProject(folder: folder, profile: profile)
if let old = ReelProject.load(folder: folder), !args.contains("fresh") { p.words = old.words; p.transcribedFiles = old.transcribedFiles }
for a in args.dropFirst() {
    let kv = a.split(separator: "=", maxSplits: 1).map(String.init)
    guard kv.count == 2 else { continue }
    switch kv[0] {
    case "tempo": p.settings.tempo = Tempo(rawValue: kv[1])!
    case "headline": p.settings.headline = kv[1]
    case "length": p.settings.lengthWithoutVoice = Double(kv[1])!
    case "level": p.settings.musicLevel = MusicLevel(rawValue: kv[1])!
    case "pause": p.settings.pauseSeconds = Double(kv[1])!
    case "template": Template(rawValue: kv[1])!.apply(to: &p.settings)
    case "insert": p.settings.insertStyle = InsertStyle(rawValue: kv[1])!
    case "end": p.settings.endCard = true; p.settings.endText = kv[1]
    case "cover": p.settings.coverText = kv[1]
    case "sfx": p.settings.sfx = kv[1] != "0"
    case "crop": p.settings.cropLandscape = kv[1] != "0"
    default: print("? \(a)")
    }
}
do {
    let t0 = Date()
    let assets = try await MediaScanner.scan(folder: folder) { _, _ in }
    print(String(format: "scan %.1fs", -t0.timeIntervalSinceNow))
    for a in assets {
        let s = a.stats
        let m = { (k: KeyPath<FrameStat, Double>) in s.isEmpty ? 0 : s.map { $0[keyPath: k] }.sorted()[s.count / 2] }
        print(a.role.rawValue, a.url.lastPathComponent, "\(Int(a.width))x\(Int(a.height))", String(format: "%.1fs luma %.0f sharp %.0f sat %.2f neutral %.2f rb %.3f g %.3f", a.duration, m(\.luma), m(\.sharpness), m(\.saturation), m(\.neutralShare), m(\.logRB), m(\.logG)), a.problem ?? "")
    }
    if Pipeline.needsTranscript(assets, p) { let t = Date(); try await Pipeline.transcribe(assets, &p) { print($0) }; print(String(format: "transcribe %.1fs", -t.timeIntervalSinceNow)) }
    if let w = p.words { print(w.map { ($0.cut ? "~" : "") + $0.text + ($0.hint.map { "[\($0)]" } ?? "") }.joined(separator: " ")) }
    let t = Date()
    let all = args.contains("variants") ? try Pipeline.variants(assets, p) { _, _ in } : [try Pipeline.make(assets, p) { _, _ in }]
    print(String(format: "build %.1fs", -t.timeIntervalSinceNow))
    for r in all {
        print(r.url.path, r.seconds, "s", r.shots, "shots", r.warnings)
        print(r.pins.map { "\($0.start):\(URL(fileURLWithPath: $0.file).lastPathComponent)\($0.insert ? $0.full ? "[full]" : "[box]" : "")" }.joined(separator: " "))
    }
    if args.contains("preview") { let t = Date(); let v = try await Preview.render(all[0].url); print(String(format: "preview %.1fs", -t.timeIntervalSinceNow), v.path, try Preview.check(v, expected: all[0].seconds, silent: all[0].silent)) }
    print("---\n" + all[0].post)
} catch { print("GREŠKA:", error.localizedDescription); exit(1) }
