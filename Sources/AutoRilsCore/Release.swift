import Foundation

/// A published version of the app on GitHub.
public struct Release: Equatable {
    public static let repo = "BojanRalic/auto-rils"
    public static let page = URL(string: "https://github.com/\(repo)/releases")!
    public var version: String, notes: String

    /// Asks GitHub for the newest release. Sends nothing about the user or the reels.
    public static func latest(from url: URL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!) async throws -> Release {
        struct Reply: Decodable { var tag_name: String; var body: String? }
        var q = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept"); q.setValue("AutoRils", forHTTPHeaderField: "User-Agent")
        do {
            let (d, r) = try await URLSession.shared.data(for: q)
            if let h = r as? HTTPURLResponse, h.statusCode != 200 { throw URLError(.badServerResponse) }
            let x = try JSONDecoder().decode(Reply.self, from: d)
            return Release(version: x.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v")), notes: x.body ?? "")
        } catch { throw RilsError("Nisam uspeo da proverim novu verziju. Proveri internet i pokušaj ponovo.") }
    }

    /// 0.10.0 is newer than 0.9.1, and 1.2 equals 1.2.0.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func n(_ s: String) -> [Int] { let p = s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }; return p + Array(repeating: 0, count: max(0, 3 - p.count)) }
        return n(b).lexicographicallyPrecedes(n(a))
    }
}

/// One page of the tutorial. The text lives in TUTORIJAL.md, so GitHub and the app always say the same.
public struct TutorialStep: Equatable, Identifiable {
    public var id: String { title }
    public var title: String, image: String?, lines: [String]

    public static func parse(_ markdown: String) -> [TutorialStep] {
        var out: [TutorialStep] = []
        for l in markdown.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if l.hasPrefix("## ") { out.append(TutorialStep(title: String(l.dropFirst(3)), image: nil, lines: [])) }
            else if !out.isEmpty, !l.isEmpty {
                if l.hasPrefix("!["), let a = l.lastIndex(of: "("), let b = l.lastIndex(of: ")") { out[out.count - 1].image = String(l[l.index(after: a)..<b]) }
                else { out[out.count - 1].lines.append(l) }
            }
        }
        return out
    }
}
