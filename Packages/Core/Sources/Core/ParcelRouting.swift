import Foundation

public enum ParcelDetailRoute: Equatable, Sendable {
    case yixiaojiSmartLocker
    case genericPickupCode
    case genericDropoffCode
}

public extension Parcel {
    static let knownNonYixiaojiLockerBrands: [String] = [
        "丰巢", "hivebox", "兔喜", "近邻宝", "菜鸟",
        "速递易", "中邮", "日日顺", "格格", "熊猫快收",
    ]

    static let explicitYixiaojiKeywords: [String] = [
        "宜小集", "yixiaoji", "iepple",
    ]

    /// Single source of truth for deciding whether a pending coded parcel routes to
    /// the native Yixiaoji Smart Locker unlock sheet and displays the trailing Unlock pill.
    func isYixiaojiSmartLocker(isSignedInToYixiaoji: Bool) -> Bool {
        guard isPending, hasPickupCode, direction == .pickup, channel == .locker else {
            return false
        }
        if source == .synced {
            return true
        }
        if !YixiaojiResponseParser.cleanMAC(lockerMAC).isEmpty
            || !YixiaojiResponseParser.cleanSiteID(lockerSiteID).isEmpty
        {
            return true
        }
        let loweredStation = stationLabel.lowercased()
        if Self.explicitYixiaojiKeywords.contains(where: { loweredStation.contains($0) }) {
            return true
        }
        if isSignedInToYixiaoji,
           !Self.knownNonYixiaojiLockerBrands.contains(where: { loweredStation.contains($0) })
        {
            return true
        }
        return false
    }

    func detailRoute(isSignedInToYixiaoji: Bool) -> ParcelDetailRoute? {
        guard isPending, hasPickupCode else { return nil }
        if direction == .outbound {
            return .genericDropoffCode
        }
        if isYixiaojiSmartLocker(isSignedInToYixiaoji: isSignedInToYixiaoji) {
            return .yixiaojiSmartLocker
        }
        return .genericPickupCode
    }
}
