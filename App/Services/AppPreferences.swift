import Core
import Foundation

nonisolated enum HomeQuickLink: String, CaseIterable, Codable, Hashable, Sendable {
    case duoduo
    case cainiao
    case sfExpress

    var url: URL {
        switch self {
        case .duoduo:
            AppDependencies.duoduoStationURL
        case .cainiao:
            AppDependencies.cainiaoStationURL
        case .sfExpress:
            AppDependencies.sfExpressURL
        }
    }

    var localizedTitle: String {
        switch self {
        case .duoduo:
            String(localized: "Duoduo ID")
        case .cainiao:
            String(localized: "Cainiao ID")
        case .sfExpress:
            String(localized: "SF Drop-off")
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .duoduo:
            String(localized: "Open Pinduoduo")
        case .cainiao:
            String(localized: "Open Cainiao")
        case .sfExpress:
            String(localized: "Open SF Express")
        }
    }

    var unavailableAlertTitle: String {
        switch self {
        case .duoduo:
            String(localized: "Can’t Open Duoduo")
        case .cainiao:
            String(localized: "Can’t Open Cainiao")
        case .sfExpress:
            String(localized: "Can’t Open SF Express")
        }
    }

    var unavailableAlertMessage: String {
        switch self {
        case .duoduo:
            String(localized: "Check that Pinduoduo is installed on this iPhone.")
        case .cainiao:
            String(localized: "Check that Cainiao is installed on this iPhone.")
        case .sfExpress:
            String(localized: "Check that SF Express is installed on this iPhone.")
        }
    }
}

protocol AppPreferencesStoring: AnyObject {
    var pickedUpRetentionPolicy: PickedUpRetentionPolicy { get set }
    var homeQuickLinks: [HomeQuickLink] { get set }
    var lastUsedChannel: PickupChannel { get set }
    var hasOpenedShortcutImport: Bool { get set }
    var retentionDaysProvider: @Sendable () -> Int? { get }
}

final nonisolated class RetentionDaysBox: @unchecked Sendable {
    private let lock = NSLock()
    private var days: Int?

    init(initialDays: Int?) {
        days = initialDays
    }

    func get() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return days
    }

    func set(_ newValue: Int?) {
        lock.lock()
        days = newValue
        lock.unlock()
    }
}

final class UserDefaultsAppPreferences: AppPreferencesStoring {
    private enum Keys {
        static let pickedUpRetention = "org.zaxh.tote.pickedUpRetention"
        static let homeQuickLinks = "org.zaxh.tote.homeQuickLinks"
        static let lastUsedChannel = "org.zaxh.tote.lastUsedChannel"
        static let hasOpenedShortcutImport = "org.zaxh.tote.hasOpenedShortcutImport"
    }

    private let defaults: UserDefaults
    private let retentionBox: RetentionDaysBox

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let initialPolicy = defaults.string(forKey: Keys.pickedUpRetention)
            .flatMap(PickedUpRetentionPolicy.init(rawValue:))
            ?? .thirtyDays
        retentionBox = RetentionDaysBox(initialDays: initialPolicy.retentionDays)
    }

    var pickedUpRetentionPolicy: PickedUpRetentionPolicy {
        get {
            defaults.string(forKey: Keys.pickedUpRetention)
                .flatMap(PickedUpRetentionPolicy.init(rawValue:))
                ?? .thirtyDays
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.pickedUpRetention)
            retentionBox.set(newValue.retentionDays)
        }
    }

    var homeQuickLinks: [HomeQuickLink] {
        get {
            guard let rawValues = defaults.stringArray(forKey: Keys.homeQuickLinks) else {
                return []
            }
            let allowed = Set(rawValues.compactMap(HomeQuickLink.init(rawValue:)))
            return HomeQuickLink.allCases.filter { allowed.contains($0) }
        }
        set {
            let ordered = HomeQuickLink.allCases.filter { newValue.contains($0) }.map(\.rawValue)
            defaults.set(ordered, forKey: Keys.homeQuickLinks)
        }
    }

    var lastUsedChannel: PickupChannel {
        get {
            defaults.string(forKey: Keys.lastUsedChannel)
                .flatMap(PickupChannel.init(rawValue:))
                ?? .station
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.lastUsedChannel)
        }
    }

    var hasOpenedShortcutImport: Bool {
        get {
            defaults.bool(forKey: Keys.hasOpenedShortcutImport)
        }
        set {
            defaults.set(newValue, forKey: Keys.hasOpenedShortcutImport)
        }
    }

    var retentionDaysProvider: @Sendable () -> Int? {
        let box = retentionBox
        return { box.get() }
    }
}

final class InMemoryAppPreferences: AppPreferencesStoring {
    private let retentionBox: RetentionDaysBox

    var pickedUpRetentionPolicy: PickedUpRetentionPolicy {
        didSet {
            retentionBox.set(pickedUpRetentionPolicy.retentionDays)
        }
    }

    var homeQuickLinks: [HomeQuickLink]
    var lastUsedChannel: PickupChannel
    var hasOpenedShortcutImport: Bool

    init(
        pickedUpRetentionPolicy: PickedUpRetentionPolicy = .thirtyDays,
        homeQuickLinks: [HomeQuickLink] = [],
        lastUsedChannel: PickupChannel = .station,
        hasOpenedShortcutImport: Bool = false
    ) {
        self.pickedUpRetentionPolicy = pickedUpRetentionPolicy
        self.homeQuickLinks = homeQuickLinks
        self.lastUsedChannel = lastUsedChannel
        self.hasOpenedShortcutImport = hasOpenedShortcutImport
        retentionBox = RetentionDaysBox(initialDays: pickedUpRetentionPolicy.retentionDays)
    }

    var retentionDaysProvider: @Sendable () -> Int? {
        let box = retentionBox
        return { box.get() }
    }
}
