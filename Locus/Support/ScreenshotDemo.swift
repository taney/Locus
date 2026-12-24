import CoreLocation
import Foundation

/// Simulator screenshot helper. Device builds ignore this unless the
/// launch argument is present (it is not a user-facing feature).
enum ScreenshotDemo {
    static let argument = "-locusScreenshotDemo"
    static let settingsArgument = "-locusScreenshotSettings"
    static let cellularArgument = "-locusScreenshotCellular"
    static let spoofArgument = "-locusScreenshotSpoof"

    /// Apple Park — public landmark, not a personal location.
    static let demoCoordinate = CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)

    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains(argument)
            || ProcessInfo.processInfo.arguments.contains(settingsArgument)
            || ProcessInfo.processInfo.arguments.contains(cellularArgument)
            || ProcessInfo.processInfo.arguments.contains(spoofArgument)
            || ProcessInfo.processInfo.arguments.contains("-locusScreenshotAbout")
    }

    static var spoofOnLaunch: Bool {
        ProcessInfo.processInfo.arguments.contains(spoofArgument)
    }

    static var openSettings: Bool {
        ProcessInfo.processInfo.arguments.contains(settingsArgument)
    }

    static var openCellular: Bool {
        ProcessInfo.processInfo.arguments.contains(cellularArgument)
    }
}
