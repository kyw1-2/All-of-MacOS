import Foundation

/// 7.62 (halving report S6): a raw-value enum that is Identifiable is
/// identified by its raw value, as 127 of them wrote out one by one. A type
/// that declares its own `id` keeps it.
public extension Identifiable where Self: RawRepresentable, RawValue: Hashable {
    var id: RawValue { rawValue }
}
