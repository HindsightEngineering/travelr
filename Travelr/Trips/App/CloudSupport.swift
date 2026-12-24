import CloudKit
import SwiftUI
import UserNotifications
import WeShouldGoDomain
import WeShouldGoSync
#if canImport(UIKit)
import UIKit
#endif

// Production pieces of the We Should Go sync spike (WeShouldGo/Spike), kept
// when the trip planner moved into Travelr: the container, CloudKit push
// registration, share acceptance and the system sharing UI. The spike's
// stack A / stack B test harness was not brought over — run
// docs/we-should-go/SHARING_CHECKLIST.md against the production
// "Share Trip" flow instead.

enum CloudConfig {
    /// Trip sync and sharing (CKSyncEngine zones `wsg.*`). Kept from We Should
    /// Go so data and shares made there carry over; it must also be listed in
    /// Travelr.entitlements.
    static let containerID = "iCloud.com.kylehamilton.weshouldgo"
    static var container: CKContainer { CKContainer(identifier: containerID) }
}

/// Routes an accepted share invitation to the trip sync service.
@MainActor
enum ShareAcceptance {
    static func accept(_ metadata: CKShare.Metadata) {
        let zoneName = metadata.share.recordID.zoneID.zoneName
        guard zoneName.hasPrefix(SyncZone.prefix), let sync = AppModel.current?.cloudSync else { return }
        Task { await sync.accept(metadata) }
    }
}

#if os(iOS)
/// Registers for CloudKit pushes and receives share invitations.
final class TravelrAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // CloudKit pushes drive CKSyncEngine.
        application.registerForRemoteNotifications()
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// Tapping a trip reminder opens that trip.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let raw = response.notification.request.content.userInfo["tripID"] as? String, let id = UUID(uuidString: raw) else { return }
        AppRouter.shared.pendingTripID = id
    }

    /// Reminders still show while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = TravelrSceneDelegate.self
        return configuration
    }
}

final class TravelrSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        // Cold launch from a share link.
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in ShareAcceptance.accept(metadata) }
        }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { @MainActor in ShareAcceptance.accept(cloudKitShareMetadata) }
    }
}
#endif

// MARK: - System sharing UI

@MainActor
enum SharePresenter {
    /// Presents the system sharing UI for an existing (already saved) share.
    static func present(_ share: CKShare, container: CKContainer, onStopSharing: @escaping @MainActor () -> Void) {
        #if os(iOS)
        guard let top = topViewController() else { return }
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowPrivate, .allowReadWrite, .allowReadOnly]
        delegate.onStopSharing = onStopSharing
        controller.delegate = delegate
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1
        )
        top.present(controller, animated: true)
        #endif
    }

    #if os(iOS)
    /// Whatever is on screen now, including sheets.
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    /// The system share sheet, for exported files and text.
    static func share(_ items: [Any]) {
        guard let top = topViewController() else { return }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // iPad shows this as a popover, which needs somewhere to point.
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(controller, animated: true)
    }

    private static let delegate = SharingDelegate()
    #endif
}

#if os(iOS)
final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    var onStopSharing: (@MainActor () -> Void)?

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: any Error) {
        print("Sharing controller failed to save share: \(error)")
    }

    func itemTitle(for csc: UICloudSharingController) -> String? {
        csc.share?[CKShare.SystemFieldKey.title] as? String
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        onStopSharing?()
    }
}
#endif
