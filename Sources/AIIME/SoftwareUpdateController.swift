import AppKit
import Foundation
import Sparkle

@MainActor
private final class SoftwareUpdatePresentationDelegate: NSObject,
    @preconcurrency SPUStandardUserDriverDelegate
{
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate _: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate else { return }
        NSApp.setActivationPolicy(.regular)
        if state.userInitiated {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func standardUserDriverDidReceiveUserAttention(
        forUpdate _: SUAppcastItem
    ) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func standardUserDriverWillFinishUpdateSession() {
        NSApp.setActivationPolicy(.accessory)
    }
}

@MainActor
final class SoftwareUpdateController: NSObject {
    static let shared = SoftwareUpdateController()

    static let releasePageURL = URL(
        string: "https://github.com/xiaomaolu/ni-input-method-releases/releases"
    )!

    private let presentationDelegate: SoftwareUpdatePresentationDelegate
    private let updaterController: SPUStandardUpdaterController

    private override init() {
        let presentationDelegate = SoftwareUpdatePresentationDelegate()
        self.presentationDelegate = presentationDelegate
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: presentationDelegate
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
            !publicKey.isEmpty,
            let requiresSignedFeed = Bundle.main.object(
                forInfoDictionaryKey: "SURequireSignedFeed"
            ) as? Bool,
            requiresSignedFeed,
            let verifiesBeforeExtraction = Bundle.main.object(
                forInfoDictionaryKey: "SUVerifyUpdateBeforeExtraction"
            ) as? Bool,
            verifiesBeforeExtraction
        else {
            return false
        }
        return feedURL.lastPathComponent == "appcast.xml"
    }

    static func validateStartup() throws {
        guard configurationIsValid else {
            throw NSError(
                domain: "com.bluuemp.inputmethod.aiime.SoftwareUpdate",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Sparkle security configuration is incomplete.",
                ]
            )
        }

        let presentationDelegate = SoftwareUpdatePresentationDelegate()
        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: presentationDelegate
        )
        try controller.updater.start()
        guard controller.updater.canCheckForUpdates else {
            throw NSError(
                domain: "com.bluuemp.inputmethod.aiime.SoftwareUpdate",
                code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Sparkle updater did not become ready.",
                ]
            )
        }
    }
}
