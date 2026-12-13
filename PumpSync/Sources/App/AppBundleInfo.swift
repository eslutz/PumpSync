import Foundation

struct AppBundleInfo: Sendable {
    static let current = AppBundleInfo()

    let version: String
    let build: String

    var versionAndBuild: String { "\(version) (\(build))" }

    init(version: String, build: String) {
        self.version = version
        self.build = build
    }

    init(bundle: Bundle = .main) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
    }
}
