@testable import App
import Core
import Foundation
import Testing
import UIKit

struct SettingsViewControllerTests {
    @Test
    func yixiaojiSectionSyncsParcelsSignsOutAndOpensSafariFallback() async {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo", defaultSiteName: "Sample Locker A1")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        env.yixiaoji.pendingParcelsResult = .success(
            YixiaojiPendingSyncBatch(
                parcels: [
                    YixiaojiRemoteParcel(
                        pickupCode: "05240000",
                        trackingNumber: "YT0000000000000",
                        cabinetName: "Sample Locker A1",
                        cabinetMAC: "MAC-A1",
                        siteID: "42"
                    ),
                ],
                isTruncated: false
            )
        )

        var parcelsChangedCount = 0
        let controller = SettingsViewController(dependencies: env.dependencies)
        controller.onParcelsChanged = { parcelsChangedCount += 1 }
        controller.loadViewIfNeeded()

        #expect(controller.navigationItem.leftBarButtonItem != nil)
        #expect(controller.navigationItem.rightBarButtonItem == nil)
        #expect(controller.isYixiaojiSignedIn)
        let syncResult = await controller.syncYixiaojiNow()
        #expect(syncResult?.added.count == 1)
        #expect(parcelsChangedCount == 1)

        controller.openYixiaojiInSafari()
        #expect(env.launcher.openedURLs == [AppDependencies.yixiaojiWebFallbackURL])

        controller.signOutYixiaoji()
        #expect(!controller.isYixiaojiSignedIn)
        #expect(env.yixiaoji.logoutCount == 1)
    }

    @Test
    func shortcutsSectionOpensAllPresetICloudLinks() {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = SettingsViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        for preset in PresetShortcut.allCases {
            controller.openShortcut(preset)
        }

        #expect(env.launcher.openedURLs == PresetShortcut.allCases.map(\.iCloudURL))
        #expect(env.launcher.openedURLs.allSatisfy { $0.host == "www.icloud.com" && $0.path.hasPrefix("/shortcuts/") })
    }

    @Test
    func settingsExposesFeedbackSectionAndPresentsFeedbackSheet() {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = SettingsViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        let collectionView = controller.view.subviews.compactMap { $0 as? UICollectionView }.first
        #expect(collectionView?.numberOfSections == 4)
        #expect(collectionView?.numberOfItems(inSection: 3) == 2)

        // Calling presentFeedback without a window safely no-ops without crashing.
        controller.presentFeedback()
        #expect(controller.presentedViewController == nil)
    }

    @Test
    func autoImportGuideSampleRunIsStrictlyInMemoryAndLeavesStoreEmpty() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let guide = AutoImportGuideViewController(dependencies: env.dependencies)
        guide.loadViewIfNeeded()

        let outcome = guide.runSampleSMSInMemory()
        #expect(outcome.sample1MatchedCode == "3-2-1048")
        #expect(outcome.sample1MatchedStation == "星河路菜鸟驿站")
        #expect(outcome.sample2Ignored)
        #expect(try env.store.load().isEmpty)

        guide.openImportSMSShortcut()
        #expect(env.launcher.openedURLs == [PresetShortcut.importSMS.iCloudURL])
        #expect(env.preferences.hasOpenedShortcutImport)
    }

    @Test
    func retentionPolicySwitchSilentWhenZeroPrunedAndPrunesOnCommit() throws {
        let day: TimeInterval = 86400
        let nowDate = Date(timeIntervalSince1970: 1_720_000_000)
        let oldDate = nowDate.addingTimeInterval(-15 * day)

        let env = TestEnvironment(now: { nowDate })
        defer { env.cleanup() }

        let seedStore = ParcelStore(directoryURL: env.directoryURL, retentionDaysProvider: { nil }, now: { oldDate })
        let added = try seedStore.add([ParsedParcelDraft(pickupCode: "3-2-1048", channel: .station)], source: .pasted)
        let id = try #require(added.added.first?.id)
        _ = try seedStore.markPickedUp(id: id)

        let controller = SettingsViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        // Extending from 30d to 90d prunes 0 -> commits silently.
        controller.selectRetentionPolicy(.ninetyDays)
        #expect(env.preferences.pickedUpRetentionPolicy == .ninetyDays)
        #expect(try env.store.load().count == 1)

        // Shortening to 7d would prune 1 -> without window does not silently prune.
        controller.selectRetentionPolicy(.sevenDays)
        #expect(env.preferences.pickedUpRetentionPolicy == .ninetyDays)
        #expect(try env.store.load().count == 1)

        // Confirming commits and prunes immediately.
        controller.commitRetentionPolicyChange(.sevenDays)
        #expect(env.preferences.pickedUpRetentionPolicy == .sevenDays)
        #expect(try env.store.load().isEmpty)
    }

    @Test
    func settingsSyncWithDelayedCabinetsPreservesConcurrentEditPickupDeleteAndAddsNewParcel() async throws {
        let token = "settings-delayed-sync-\(UUID().uuidString)"
        let session = YixiaojiSession(uid: "1001", token: token, username: "demo", defaultSiteID: "42")
        let sessionStore = InMemoryYixiaojiSessionStore(session: session)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TokenRoutedYixiaojiURLProtocol.self]
        let liveClient = LiveYixiaojiClient(sessionStore: sessionStore, urlSession: URLSession(configuration: config))

        let cabinetsStarted = DispatchSemaphore(value: 0)
        let allowCabinetsToFinish = DispatchSemaphore(value: 0)

        TokenRoutedYixiaojiURLProtocol.register(token: token) { request in
            switch request.url?.path ?? "" {
            case "/api/wechat/search":
                return (
                    200,
                    Data(
                        #"{"code":1,"data":[{"take_code":"05240301","order_sn":"YT0000000000301","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240302","order_sn":"YT0000000000302","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240303","order_sn":"YT0000000000303","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240399","order_sn":"YT0000000000399","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0}]}"#.utf8
                    )
                )
            case "/api/express/getLocalizationList":
                cabinetsStarted.signal()
                _ = allowCabinetsToFinish.wait(timeout: .now() + 5)
                return (
                    200,
                    Data(
                        #"{"code":1,"data":{"express_uids":"42","data":[{"id":42,"name":"Sample Locker A1","address":"Demo Road 1","city":"Demo City","mac":"MAC-A1"}]}}"#.utf8
                    )
                )
            default:
                return (404, Data())
            }
        }
        defer {
            allowCabinetsToFinish.signal()
            TokenRoutedYixiaojiURLProtocol.unregister(token: token)
        }

        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToteSettingsSyncTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let store = ParcelStore(directoryURL: directoryURL)
        let dependencies = AppDependencies(
            parcelStore: store,
            clipboard: FakeClipboardService(),
            launcher: FakeExternalLauncher(),
            yixiaoji: liveClient,
            feedback: FakeFeedbackService(),
            notificationCenter: NotificationCenter()
        )

        let seeded = try store.add(
            [
                ParsedParcelDraft(pickupCode: "05240301", trackingNumber: "YT0000000000301", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240302", trackingNumber: "YT0000000000302", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240303", trackingNumber: "YT0000000000303", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
            ],
            source: .synced
        ).added
        let editedParcel = seeded[0]
        let pickedUpParcel = seeded[1]
        let deletedParcel = seeded[2]

        let controller = SettingsViewController(dependencies: dependencies)
        controller.loadViewIfNeeded()

        let syncTask = Task { await controller.syncYixiaojiNow() }

        let didPauseAtCabinets = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let result = cabinetsStarted.wait(timeout: .now() + 5)
                continuation.resume(returning: result == .success)
            }
        }
        try #require(didPauseAtCabinets)

        var renamed = editedParcel
        renamed.stationLabel = "Renamed In Flight"
        try store.update(renamed)
        try store.markPickedUp(id: pickedUpParcel.id)
        try store.delete(id: deletedParcel.id)

        allowCabinetsToFinish.signal()
        let syncResult = await syncTask.value
        #expect(syncResult?.added.map(\.pickupCode) == ["05240399"])
        #expect(syncResult?.updated.isEmpty == true)
        #expect(syncResult?.markedPickedUpCount == 0)

        let persisted = try store.load()
        #expect(persisted.count == 3)

        let persistedEdited = try #require(persisted.first(where: { $0.id == editedParcel.id }))
        #expect(persistedEdited.isPending)
        #expect(persistedEdited.stationLabel == "Renamed In Flight")

        let persistedPickedUp = persisted.filter { $0.pickupCode == "05240302" }
        #expect(persistedPickedUp.count == 1)
        #expect(!persistedPickedUp[0].isPending)

        #expect(!persisted.contains(where: { $0.pickupCode == "05240303" }))

        let persistedNew = try #require(persisted.first(where: { $0.pickupCode == "05240399" }))
        #expect(persistedNew.isPending)
        #expect(persistedNew.stationLabel == "Sample Locker A1")
    }
}
