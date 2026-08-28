import AppKit
import Foundation
import Sparkle

@MainActor
final class SoftwareUpdateController: NSObject {
    static let shared = SoftwareUpdateController()

    static let releasePageURL = URL(
        string: "https://github.com/xiaomaolu/ni-input-method-releases/releases"
    )!

    private let updaterController: SPUStandardUpdaterController

    private override init() {
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        super.init()
    }

    var automaticallyChecksForUpdates: Bool {
        get { updaterController.updater.automaticallyChecksForUpdates }
        set { updaterController.updater.automaticallyChecksForUpdates = newValue }
    }

    var lastUpdateCheckDate: Date? {
        updaterController.updater.lastUpdateCheckDate
    }

    var feedURL: URL? {
        updaterController.updater.feedURL
    }

    func checkForUpdates() {
        checkForUpdates(nil)
    }

    @objc(checkForUpdates:)
    func checkForUpdates(_: Any?) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        updaterController.checkForUpdates(nil)
    }

    func openReleasePage() {
        NSWorkspace.shared.open(Self.releasePageURL)
    }

    static var configurationIsValid: Bool {
        guard
            let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL")
                as? String,
            let feedURL = URL(string: feed),
            feedURL.scheme == "https",
            let publicKey = Bundle.main.object(
                forInfoDictionaryKey: "SUPublicEDKey"
            ) as? String,
            !publicKey.isEmpty
        else {
            return false
        }
        return feedURL.lastPathComponent == "appcast.xml"
    }
}
