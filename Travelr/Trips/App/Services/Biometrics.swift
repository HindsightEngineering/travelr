import Foundation
import LocalAuthentication

/// Face ID / Touch ID with passcode fallback, for revealing or copying Travel ID numbers (spec §4, §5.4).
enum Biometrics {
    static let requireKey = "device.requireFaceIDForTravelIDs"

    /// On by default (spec §5.5).
    static var isRequired: Bool {
        UserDefaults.standard.object(forKey: requireKey) as? Bool ?? true
    }

    static func authenticate(reason: String) async -> Bool {
        guard isRequired else { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode set on the device: nothing stronger to check against.
            return true
        }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
