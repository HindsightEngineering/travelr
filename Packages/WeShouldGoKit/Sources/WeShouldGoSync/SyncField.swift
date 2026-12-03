import CloudKit
import Foundation

/// One synced property: how to read it into a CKRecord value and write it back.
/// Values are compared as `NSObject`s to find which fields this device changed.
public struct SyncField<Model: AnyObject> {
    public enum Storage { case plain, encrypted, asset }

    public let key: String
    public let storage: Storage
    let read: (Model) -> NSObject?
    let write: (Model, NSObject?) -> Void

    // MARK: Builders

    public static func string(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, String>, encrypted: Bool = false) -> Self {
        Self(key: key, storage: encrypted ? .encrypted : .plain,
             read: { $0[keyPath: keyPath] as NSString },
             write: { model, value in model[keyPath: keyPath] = (value as? String) ?? "" })
    }

    public static func optionalString(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, String?>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath].map { $0 as NSString } },
             write: { model, value in model[keyPath: keyPath] = value as? String })
    }

    public static func int(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Int>) -> Self {
        Self(key: key, storage: .plain,
             read: { NSNumber(value: $0[keyPath: keyPath]) },
             write: { model, value in model[keyPath: keyPath] = (value as? NSNumber)?.intValue ?? 0 })
    }

    public static func optionalInt(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Int?>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath].map { NSNumber(value: $0) } },
             write: { model, value in model[keyPath: keyPath] = (value as? NSNumber)?.intValue })
    }

    public static func optionalDouble(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Double?>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath].map { NSNumber(value: $0) } },
             write: { model, value in model[keyPath: keyPath] = (value as? NSNumber)?.doubleValue })
    }

    public static func bool(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Bool>) -> Self {
        Self(key: key, storage: .plain,
             read: { NSNumber(value: $0[keyPath: keyPath]) },
             write: { model, value in model[keyPath: keyPath] = (value as? NSNumber)?.boolValue ?? false })
    }

    public static func date(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Date>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath] as NSDate },
             write: { model, value in if let date = value as? Date { model[keyPath: keyPath] = date } })
    }

    public static func optionalDate(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Date?>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath].map { $0 as NSDate } },
             write: { model, value in model[keyPath: keyPath] = value as? Date })
    }

    public static func optionalData(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Data?>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath].map { $0 as NSData } },
             write: { model, value in model[keyPath: keyPath] = value as? Data })
    }

    /// Large binary (attachments, cover images) as a CKAsset (encrypted by CloudKit by default).
    public static func asset(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Data?>) -> Self {
        Self(key: key, storage: .asset,
             read: { $0[keyPath: keyPath].map { $0 as NSData } },
             write: { model, value in model[keyPath: keyPath] = value as? Data })
    }

    public static func optionalUUID(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, UUID?>) -> Self {
        Self(key: key, storage: .plain,
             read: { $0[keyPath: keyPath].map { $0.uuidString as NSString } },
             write: { model, value in model[keyPath: keyPath] = (value as? String).flatMap(UUID.init(uuidString:)) })
    }

    /// Any Codable value (structs, arrays, dictionaries) as JSON with stable key order.
    public static func codable<Value: Codable>(_ key: String, _ keyPath: ReferenceWritableKeyPath<Model, Value>, default fallback: @escaping @autoclosure () -> Value) -> Self {
        Self(key: key, storage: .plain,
             read: { model in
                 let encoder = JSONEncoder()
                 encoder.outputFormatting = .sortedKeys
                 return (try? encoder.encode(model[keyPath: keyPath])).map { $0 as NSData }
             },
             write: { model, value in
                 guard let data = value as? Data, let decoded = try? JSONDecoder().decode(Value.self, from: data) else {
                     model[keyPath: keyPath] = fallback()
                     return
                 }
                 model[keyPath: keyPath] = decoded
             })
    }
}

/// Reading and writing a field on a CKRecord, honoring encryption and assets.
extension CKRecord {
    func value<Model>(for field: SyncField<Model>) -> NSObject? {
        switch field.storage {
        case .plain:
            return self[field.key] as? NSObject
        case .encrypted:
            return encryptedValues[field.key] as? NSObject
        case .asset:
            guard let asset = self[field.key] as? CKAsset, let url = asset.fileURL else { return nil }
            return (try? Data(contentsOf: url)).map { $0 as NSData }
        }
    }

    func setValue<Model>(_ value: NSObject?, for field: SyncField<Model>) {
        switch field.storage {
        case .plain:
            self[field.key] = value as? CKRecordValue
        case .encrypted:
            encryptedValues[field.key] = value as? CKRecordValue
        case .asset:
            guard let data = value as? Data else {
                self[field.key] = nil
                return
            }
            let url = FileManager.default.temporaryDirectory.appending(path: "ckasset-\(UUID().uuidString)")
            do {
                #if os(iOS)
                try data.write(to: url, options: .completeFileProtection)
                #else
                try data.write(to: url)
                #endif
                self[field.key] = CKAsset(fileURL: url)
            } catch {
                self[field.key] = nil
            }
        }
    }
}
