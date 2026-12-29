import Foundation

/// NSCache synchronizes lookup, insertion and eviction. Configure its limits
/// before publication and expose only those thread-safe operations, immutable
/// String keys and Sendable values, not the mutable NSCache itself.
final class ClipboardRenderCache<Value: AnyObject & Sendable>: @unchecked Sendable {
    private let storage = NSCache<NSString, Value>()

    init(countLimit: Int, totalCostLimit: Int = 0) {
        storage.countLimit = countLimit
        storage.totalCostLimit = totalCostLimit
    }

    func object(forKey key: String) -> Value? { storage.object(forKey: key as NSString) }
    func setObject(_ value: Value, forKey key: String, cost: Int = 0) {
        storage.setObject(value, forKey: key as NSString, cost: cost)
    }
    func removeAllObjects() { storage.removeAllObjects() }
}
