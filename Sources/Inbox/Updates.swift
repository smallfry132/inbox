import Foundation
import Sparkle

/// Updates outside the App Store, with Sparkle: the appcast on the website lists new versions,
/// each signed with a key only the maker has (EdDSA), so nobody can slip in another build.
/// The only connection Inbox makes that isn't to your mail servers; it sends no details about
/// this Mac (no system profile), and it can be turned off (Settings › About).
@MainActor
final class Updates {
    static let shared = Updates()

    /// Not in the demo (made-up mail, never online) or when run from source.
    private let controller = SPUStandardUpdaterController(
        startingUpdater: !MailStore.demo && Bundle.main.bundleURL.pathExtension == "app",
        updaterDelegate: nil, userDriverDelegate: nil)

    var canCheck: Bool { controller.updater.canCheckForUpdates }

    func check() { controller.checkForUpdates(nil) }

    var automatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }
}
