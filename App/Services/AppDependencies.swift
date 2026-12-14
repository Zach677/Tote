import Core
import Foundation

extension Notification.Name {
    nonisolated static let toteParcelsDidChange = Notification.Name("org.zaxh.tote.parcelsDidChange")
    nonisolated static let totePreferencesDidChange = Notification.Name("org.zaxh.tote.preferencesDidChange")
}

struct AppDependencies {
    nonisolated static let duoduoStationURL = URL(string: "pinduoduo://com.xunmeng.pinduoduo/mdkd/package")!
    nonisolated static let cainiaoStationURL = URL(string: "cainiao://desktop/station_code")!
    nonisolated static let sfExpressURL = URL(string: "sfexpress://")!
    nonisolated static let yixiaojiWebFallbackURL = URL(string: "https://ai.iepple.com/h5/#/")!

    let parcelStore: ParcelStore
    let clipboard: any ClipboardManaging
    let launcher: any ExternalLaunching
    let yixiaoji: any YixiaojiServicing
    let feedback: any FeedbackServicing
    let preferences: any AppPreferencesStoring
    let imageRecognizer: any ImageTextRecognizing
    let notificationCenter: NotificationCenter
    let parser: PickupParser
    let deduplicator: ParcelDeduplicator
    let now: @Sendable () -> Date

    init(
        parcelStore: ParcelStore,
        clipboard: any ClipboardManaging,
        launcher: any ExternalLaunching,
        yixiaoji: any YixiaojiServicing,
        feedback: any FeedbackServicing = LiveFeedbackClient(),
        preferences: any AppPreferencesStoring = InMemoryAppPreferences(),
        imageRecognizer: any ImageTextRecognizing = VisionImageTextRecognizer(),
        notificationCenter: NotificationCenter = .default,
        parser: PickupParser = PickupParser(),
        deduplicator: ParcelDeduplicator = ParcelDeduplicator(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.parcelStore = parcelStore
        self.clipboard = clipboard
        self.launcher = launcher
        self.yixiaoji = yixiaoji
        self.feedback = feedback
        self.preferences = preferences
        self.imageRecognizer = imageRecognizer
        self.notificationCenter = notificationCenter
        self.parser = parser
        self.deduplicator = deduplicator
        self.now = now
    }

    static func liveParcelStore(preferences: any AppPreferencesStoring = UserDefaultsAppPreferences()) -> ParcelStore {
        let baseDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let toteDirectory = baseDirectory.appendingPathComponent("Tote", isDirectory: true)
        return ParcelStore(
            directoryURL: toteDirectory,
            retentionDaysProvider: preferences.retentionDaysProvider
        )
    }

    static func live() -> AppDependencies {
        let preferences = UserDefaultsAppPreferences()
        let sessionStore = KeychainYixiaojiSessionStore()

        return AppDependencies(
            parcelStore: liveParcelStore(preferences: preferences),
            clipboard: SystemClipboardService(),
            launcher: SystemExternalLauncher(),
            yixiaoji: LiveYixiaojiClient(sessionStore: sessionStore),
            preferences: preferences
        )
    }
}
