import Foundation
import ImageIO

/// Talks to a private, windowless FilmCraft engine: one JSON request and one JSON reply per line.
final class FilmCraft {
    private let process = Process(), input = Pipe(), output = Pipe()
    private var id = 0, buffer = Data()

    init() throws {
        process.executableURL = try Tools.find("filmcraft-cli")
        process.arguments = ["mcp"]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        _ = try rpc("initialize", ["protocolVersion": "2024-11-05", "capabilities": [:], "clientInfo": ["name": "auto-rils", "version": "1"]])
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }
    deinit { close() }
    func close() { try? input.fileHandleForWriting.close(); if process.isRunning { process.terminate() } }

    private func send(_ o: [String: Any]) throws {
        var d = try JSONSerialization.data(withJSONObject: o); d.append(10)
        try input.fileHandleForWriting.write(contentsOf: d)
    }
    private func line() throws -> Data {
        while true {
            if let i = buffer.firstIndex(of: 10) { let l = buffer[..<i]; buffer = Data(buffer[(i + 1)...]); return Data(l) }
            let d = output.fileHandleForReading.availableData
            guard !d.isEmpty else { throw RilsError("FilmCraft motor je neočekivano stao.") }
            buffer.append(d)
        }
    }
    private func rpc(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        id += 1
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        while true {
            guard let r = try JSONSerialization.jsonObject(with: line()) as? [String: Any], r["id"] as? Int == id else { continue }
            if let e = r["error"] as? [String: Any] { throw RilsError("FilmCraft: \(e["message"] ?? "greška")") }
            return r["result"] as? [String: Any] ?? [:]
        }
    }
    func tool(_ name: String, _ args: [String: Any] = [:]) throws -> Any {
        let r = try rpc("tools/call", ["name": name, "arguments": args])
        let t = (r["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.first ?? ""
        if r["isError"] as? Bool == true { throw RilsError("FilmCraft: \(t)") }
        return (try? JSONSerialization.jsonObject(with: Data(t.utf8), options: .fragmentsAllowed)) ?? t
    }
    /// One full picture of the timeline.
    func image(seconds: Double, side: Int) throws -> CGImage? {
        let r = try rpc("tools/call", ["name": "render_frame", "arguments": ["seconds": seconds, "max_side": side]])
        guard let b = (r["content"] as? [[String: Any]])?.compactMap({ $0["data"] as? String }).first, let d = Data(base64Encoded: b),
              let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }
    @discardableResult func run(_ command: String, _ params: [String: Any] = [:]) throws -> [String: Any] {
        do { return try tool("command_run", ["id": command, "params": params]) as? [String: Any] ?? [:] }
        catch let e as RilsError { throw RilsError("\(e.message) (\(command))") }
    }
}
