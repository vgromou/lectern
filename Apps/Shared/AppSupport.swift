import Foundation

/// Code shared by the three apps lives in LecternUI; this file keeps the Shared group in the project.
enum AppSupport {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
}
