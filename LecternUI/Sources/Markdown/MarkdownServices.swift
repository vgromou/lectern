import Foundation
import Compression

/// PlantUML rendering: a local `plantuml` first (Homebrew or PATH), a server only with the reader's consent.
public enum PlantUML {
    public enum Outcome: Sendable, Equatable {
        case svg(String)
        case failed(String)
        /// No local renderer and no consent for a server: show the source.
        case needsConsent
    }

    /// Path of a local `plantuml` script, if installed.
    nonisolated public static func localExecutable(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
        dirs += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for d in dirs {
            let p = (d as NSString).appendingPathComponent("plantuml")
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    nonisolated public static func render(_ source: String, allowServer: Bool, server: String) async -> Outcome {
        if let exe = localExecutable() {
            return await runLocal(exe, source)
        }
        guard allowServer, let url = serverURL(source, server: server) else { return .needsConsent }
        do {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("image/svg+xml", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 || http.statusCode == 400,
                  let svg = String(data: data, encoding: .utf8), svg.contains("<svg") else {
                return .failed(String(localized: "The PlantUML server didn’t return a diagram."))
            }
            return .svg(svg)
        } catch {
            return .failed(String(localized: "The PlantUML server can’t be reached."))
        }
    }

    nonisolated static func runLocal(_ exe: String, _ source: String) async -> Outcome {
        await withCheckedContinuation { (cont: CheckedContinuation<Outcome, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = ["-tsvg", "-pipe", "-charset", "UTF-8", "-Playout=smetana"]
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
                env["JAVA_TOOL_OPTIONS"] = "-Djava.awt.headless=true"
                p.environment = env
                let input = Pipe(), output = Pipe(), errors = Pipe()
                p.standardInput = input
                p.standardOutput = output
                p.standardError = errors
                do { try p.run() } catch {
                    cont.resume(returning: .failed(String(localized: "Couldn’t run plantuml.")))
                    return
                }
                let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timer)
                input.fileHandleForWriting.write(Data(source.utf8))
                try? input.fileHandleForWriting.close()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                _ = errors.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                timer.cancel()
                if let svg = String(data: data, encoding: .utf8), svg.contains("<svg") {
                    cont.resume(returning: .svg(svg))
                } else {
                    cont.resume(returning: .failed(String(localized: "plantuml couldn’t render the diagram.")))
                }
            }
        }
    }

    /// `<server>/svg/<encoded>` with PlantUML's deflate + custom base64 text encoding.
    nonisolated public static func serverURL(_ source: String, server: String) -> URL? {
        guard let deflated = deflate(Data(source.utf8)) else { return nil }
        let base = server.hasSuffix("/") ? String(server.dropLast()) : server
        return URL(string: base + "/svg/" + encode64(deflated))
    }

    nonisolated static func deflate(_ data: Data) -> Data? {
        let capacity = max(64, data.count + 1024)
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return out.prefix(written)
    }

    nonisolated static func encode64(_ data: Data) -> String {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_")
        var out = ""
        let bytes = [UInt8](data)
        var i = 0
        while i < bytes.count {
            let b1 = Int(bytes[i])
            let b2 = i + 1 < bytes.count ? Int(bytes[i + 1]) : 0
            let b3 = i + 2 < bytes.count ? Int(bytes[i + 2]) : 0
            out.append(alphabet[b1 >> 2])
            out.append(alphabet[((b1 & 0x3) << 4) | (b2 >> 4)])
            out.append(alphabet[((b2 & 0xF) << 2) | (b3 >> 6)])
            out.append(alphabet[b3 & 0x3F])
            i += 3
        }
        return out
    }
}

/// Loads a remote image for the page as a data URL (only after the reader allows it).
public enum RemoteImage {
    nonisolated public static func load(_ url: URL) async -> Result<String, Error> {
        guard url.scheme == "https" || url.scheme == "http" else { return .failure(URLError(.unsupportedURL)) }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
            guard data.count < 25_000_000 else { return .failure(URLError(.dataLengthExceedsMaximum)) }
            let mime = response.mimeType ?? "image/png"
            guard mime.hasPrefix("image/") else { return .failure(URLError(.cannotDecodeContentData)) }
            return .success("data:\(mime);base64," + data.base64EncodedString())
        } catch {
            return .failure(error)
        }
    }
}
