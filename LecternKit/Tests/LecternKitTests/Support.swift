import Foundation

/// Locates repository files from the test source location.
enum Fixtures {
    static let repoRoot: URL = {
        // .../LecternKit/Tests/LecternKitTests/Support.swift → repo root
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }()

    static func sample(_ name: String) -> String {
        let url = repoRoot.appendingPathComponent("Samples").appendingPathComponent(name)
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func sampleBytes(_ name: String) -> [UInt8] {
        let url = repoRoot.appendingPathComponent("Samples").appendingPathComponent(name)
        return Array((try? Data(contentsOf: url)) ?? Data())
    }

    static func golden(_ name: String) -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Golden").appendingPathComponent(name)
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}
