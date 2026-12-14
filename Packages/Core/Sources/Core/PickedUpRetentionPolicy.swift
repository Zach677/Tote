import Foundation

public enum PickedUpRetentionPolicy: String, CaseIterable, Codable, Hashable, Sendable {
    case sevenDays
    case thirtyDays
    case ninetyDays
    case forever

    public var retentionDays: Int? {
        switch self {
        case .sevenDays:
            7
        case .thirtyDays:
            30
        case .ninetyDays:
            90
        case .forever:
            nil
        }
    }
}
