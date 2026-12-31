import AppKit
import Sparkle

/// Where Hindola lives on the web. Buying goes through the site's pricing
/// section, so the checkout links live in one place (site/config.js).
enum Links {
    static let site = URL(string: "https://hindola.app")!
    static let purchase = URL(string: "https://hindola.app/#pricing")!
    static let supportEmail = "support@hindola.app"
}

/// Automatic updates through Sparkle, signed with the release key.
final class Updates {
    static let shared = Updates()

    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil,
                                                               userDriverDelegate: nil)

    /// No feed configured (a development build): don't contact anything.
    var configured: Bool {
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let host = URL(string: feed)?.host else { return false }
        return host != "example.com"
    }

    func start() {
        guard configured else { return }
        controller.startUpdater()
    }

    func check() {
        guard configured else {
            let alert = NSAlert()
            alert.messageText = "Updates aren't set up in this build."
            alert.runModal()
            return
        }
        controller.checkForUpdates(nil)
    }
}
