import Foundation
import FoundationModels

/// Whether on-device AI features can be shown. Everything outside AI works without it (spec §2).
public enum AIAvailability {
    public static var isOnDeviceModelAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }
}
