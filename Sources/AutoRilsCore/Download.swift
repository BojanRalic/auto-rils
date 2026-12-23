import Foundation
import CryptoKit

/// A large download that survives a broken connection: what has arrived stays in a ".part" file and the next attempt goes on from there.
final class Download: NSObject, URLSessionDataDelegate {
    private let file: FileHandle, size: Int64, progress: (Double) -> Void
    private var have: Int64, problem: Error?, done: CheckedContinuation<Void, Error>?

    private init(_ part: URL, size: Int64, progress: @escaping (Double) -> Void) throws {
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        file = try FileHandle(forWritingTo: part); have = Int64(try file.seekToEnd())
        if have > size { try file.truncate(atOffset: 0); have = 0 }
        self.size = size; self.progress = progress
    }

    static func fetch(_ source: URL, to target: URL, size: Int64, sha256: String, progress: @escaping (Double) -> Void) async throws {
        let fm = FileManager.default, part = target.appendingPathExtension("part")
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        var tries = 0
        while true {
            let d = try Download(part, size: size, progress: progress), before = d.have
            if before == size { try d.file.close(); break }
            do { try await d.go(source); try d.file.close() } catch {
                try? d.file.close()
                try Task.checkCancellation()
                if (error as? URLError)?.code == .cannotWriteToFile { throw RilsError("Nema dovoljno mesta na disku. Oslobodi prostor i klikni ponovo.") }
                tries = d.have > before ? 0 : tries + 1 // as long as something arrives it keeps going
                guard tries < 5 else { throw RilsError("Preuzimanje je stalo. Proveri internet i klikni ponovo, nastavlja se tamo gde je stalo.") }
                try await Task.sleep(for: .seconds(2))
            }
        }
        let sum = try await Task.detached {
            let f = try FileHandle(forReadingFrom: part); defer { try? f.close() }
            var h = SHA256()
            while let d = try f.read(upToCount: 1 << 22), !d.isEmpty { h.update(data: d) }
            return h.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
        guard sum == sha256 else { try? fm.removeItem(at: part); throw RilsError("Preuzeti fajl nije ispravan. Klikni ponovo.") }
        try? fm.removeItem(at: target)
        try fm.moveItem(at: part, to: target)
    }

    private func go(_ source: URL) async throws {
        var r = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if have > 0 { r.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil), task = session.dataTask(with: r)
        defer { session.invalidateAndCancel() }
        try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { done = $0; task.resume() } } onCancel: { task.cancel() }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        switch (r as? HTTPURLResponse)?.statusCode {
        case 206: completionHandler(.allow)
        case 200: // the server sends everything again
            do { try file.truncate(atOffset: 0); have = 0; completionHandler(.allow) } catch { problem = error; completionHandler(.cancel) }
        default: problem = URLError(.badServerResponse); completionHandler(.cancel)
        }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
        guard problem == nil else { return }
        do { try file.write(contentsOf: d); have += Int64(d.count); progress(min(1, Double(have) / Double(size))) }
        catch { problem = URLError(.cannotWriteToFile); dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        if let e = problem ?? e { done?.resume(throwing: e) } else if have < size { done?.resume(throwing: URLError(.networkConnectionLost)) } else { done?.resume() }
        done = nil
    }
}
