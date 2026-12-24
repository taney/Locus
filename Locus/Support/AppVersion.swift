import Foundation

enum AppVersion {
    static var marketing: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    static var display: String {
        "\(marketing) (\(build))"
    }

    static var aboutLine: String {
        "Version \(marketing)  ·  Build \(build)"
    }
}
