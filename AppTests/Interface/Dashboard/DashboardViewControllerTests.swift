@testable import App
import Core
import Foundation
import Testing
import UIKit

struct DashboardViewControllerTests {
    @Test
    func emptyPendingHidesQuickLinksByDefaultAndShowsStripOnlyWhenEnabled() {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        #expect(controller.dataSource.snapshot().sectionIdentifiers == [.empty])
        #expect(controller.dataSource.snapshot().itemIdentifiers(inSection: .empty) == [.empty(isPending: true)])

        env.preferences.homeQuickLinks = [.duoduo, .cainiao]
        env.notificationCenter.post(name: .totePreferencesDidChange, object: nil)

        #expect(controller.dataSource.snapshot().sectionIdentifiers == [.shortcutsStrip, .empty])
    }

    @Test
    func pendingOrdersNaturalStationsThenChannelsThenOutboundThenAwaitingCode() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        _ = try env.store.add(
            [
                ParsedParcelDraft(pickupCode: "5-1-2207", channel: .jd, stationLabel: "Demo Station B"),
                ParsedParcelDraft(pickupCode: "12-3-0000", channel: .station, stationLabel: "North Pickup Point"),
                ParsedParcelDraft(trackingNumber: "YT0000000000000", channel: .other, note: "Demo Item"),
                ParsedParcelDraft(pickupCode: "A03-8821", channel: .locker, stationLabel: "Sample Locker A1"),
                ParsedParcelDraft(direction: .outbound, pickupCode: "TH-9048", channel: .station, stationLabel: "Maple Rd Return Point"),
            ],
            source: .pasted
        )

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        let snapshot = controller.dataSource.snapshot()
        #expect(snapshot.sectionIdentifiers == [
            .stationGroup("North Pickup Point"),
            .channel(.locker),
            .channel(.jd),
            .outbound,
            .awaitingCode,
        ])
        #expect(controller.groups.pendingCount == 5)
    }

    @Test
    func tappingRowsRoutesYixiaojiToLockerSheetOthersToGenericDetailAndTrackingOnlyToCopy() throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [
                ParsedParcelDraft(pickupCode: "12-3-0000", channel: .station, stationLabel: "North Pickup Point"),
                ParsedParcelDraft(pickupCode: "84920317", channel: .locker, stationLabel: "Sample Locker A1"),
                ParsedParcelDraft(pickupCode: "61047782", channel: .locker, stationLabel: "梧桐街丰巢柜"),
                ParsedParcelDraft(direction: .outbound, pickupCode: "TH-9048", channel: .station, stationLabel: "Maple Rd Return Point"),
                ParsedParcelDraft(trackingNumber: "YT0000000000000", channel: .sfExpress, note: "Demo Item"),
            ],
            source: .pasted
        ).added

        let stationParcel = try #require(added.first { $0.pickupCode == "12-3-0000" })
        let yixiaojiParcel = try #require(added.first { $0.pickupCode == "84920317" })
        let hiveBoxParcel = try #require(added.first { $0.pickupCode == "61047782" })
        let outboundParcel = try #require(added.first { $0.pickupCode == "TH-9048" })
        let trackingOnlyParcel = try #require(added.first { $0.isTrackingOnly })

        let controller = DashboardViewController(dependencies: env.dependencies)
        var openedLockerParcels: [Parcel] = []
        var openedDetailParcels: [Parcel] = []
        controller.onOpenLocker = { openedLockerParcels.append($0) }
        controller.onOpenDetailSheet = { openedDetailParcels.append($0) }
        controller.loadViewIfNeeded()

        controller.handleSelection(of: .parcel(stationParcel.id), sourceView: controller.view)
        controller.handleSelection(of: .parcel(hiveBoxParcel.id), sourceView: controller.view)
        controller.handleSelection(of: .parcel(outboundParcel.id), sourceView: controller.view)
        #expect(openedDetailParcels.map(\.id) == [stationParcel.id, hiveBoxParcel.id, outboundParcel.id])

        controller.handleSelection(of: .parcel(yixiaojiParcel.id), sourceView: controller.view)
        #expect(openedLockerParcels.map(\.id) == [yixiaojiParcel.id])
        #expect(controller.lastPresentedLockerParcel?.id == yixiaojiParcel.id)

        controller.handleSelection(of: .parcel(trackingOnlyParcel.id), sourceView: controller.view)
        #expect(env.clipboard.lastCopied == "YT0000000000000")
        #expect(env.launcher.openedURLs.isEmpty)

        controller.openQuickLink(.duoduo)
        controller.openQuickLink(.cainiao)
        controller.openQuickLink(.sfExpress)
        #expect(env.launcher.openedURLs == [
            AppDependencies.duoduoStationURL,
            AppDependencies.cainiaoStationURL,
            AppDependencies.sfExpressURL,
        ])
    }

    @Test
    func undoToastRestoresMarkPickedUpRestoreAndDeleteWithoutDataLoss() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let parcel = try #require(
            try env.store.add(
                [ParsedParcelDraft(pickupCode: "3-2-1048", channel: .station, stationLabel: "星河路菜鸟驿站")],
                source: .pasted
            ).added.first
        )

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        // Mark picked up -> undo restores to pending
        #expect(controller.markParcelPickedUp(id: parcel.id))
        #expect(controller.groups.pendingCount == 0)
        #expect(controller.copyToastView.isUndoVisible)
        controller.copyToastView.triggerUndo()
        #expect(controller.groups.pendingCount == 1)
        #expect(controller.groups.pickedUp.isEmpty)

        // Pick up again, restore, then undo restore -> returns to pickedUp
        #expect(controller.markParcelPickedUp(id: parcel.id))
        let pickedDate = try #require(controller.parcelsByID[parcel.id]?.pickedUpAt)
        #expect(controller.restoreParcel(id: parcel.id))
        #expect(controller.groups.pendingCount == 1)
        controller.copyToastView.triggerUndo()
        #expect(controller.groups.pickedUp.count == 1)
        #expect(controller.parcelsByID[parcel.id]?.pickedUpAt == pickedDate)

        // Delete -> undo restores exact parcel
        #expect(controller.deleteParcel(id: parcel.id))
        #expect(controller.parcels.isEmpty)
        controller.copyToastView.triggerUndo()
        #expect(controller.parcels.count == 1)
        #expect(controller.parcels[0].id == parcel.id)
    }

    @Test
    func contextMenuCategorySwitchClearsSyncedLockerTargetViaCore() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let synced = try #require(
            try env.store.syncSyncedParcels([
                ParsedParcelDraft(
                    pickupCode: "84920317",
                    channel: .locker,
                    stationLabel: "Sample Locker A1",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
            ]).added.first
        )

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        #expect(controller.updateParcelCategory(id: synced.id, direction: .outbound, channel: .station))
        let persisted = try #require(try env.store.load().first { $0.id == synced.id })
        #expect(persisted.direction == .outbound)
        #expect(persisted.channel == .station)
        #expect(persisted.source == .manual)
        #expect(persisted.lockerMAC.isEmpty)
        #expect(persisted.lockerSiteID.isEmpty)
    }

    @Test
    func pullToRefreshSyncsYixiaojiParcelsWhenSignedIn() async {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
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

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        let result = await controller.syncYixiaojiIfSignedIn()
        #expect(result?.added.count == 1)
        #expect(controller.parcels.count == 1)
        #expect(controller.parcels.first?.channel == .locker)
        #expect(controller.parcels.first?.lockerMAC == "MAC-A1")
        #expect(controller.parcels.first?.stationLabel == "Sample Locker A1")
    }

    @Test
    func swipeMutationsAndSegmentSwitchPersistStateChanges() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let added = try env.store.add(
            [
                ParsedParcelDraft(pickupCode: "4-2-1048", channel: .station, stationLabel: "North Pickup Point"),
            ],
            source: .pasted
        ).added
        let parcelID = try #require(added.first?.id)

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        let pendingIndexPath = try #require(controller.dataSource.indexPath(for: .parcel(parcelID)))
        let pendingSwipe = try #require(
            controller.makeTrailingSwipeActions(for: pendingIndexPath, isPickedUp: false)
        )
        #expect(pendingSwipe.actions.count == 2)
        #expect(pendingSwipe.performsFirstActionWithFullSwipe)
        #expect(pendingSwipe.actions[0].style == .normal)
        #expect(pendingSwipe.actions[1].style == .destructive)

        #expect(controller.markParcelPickedUp(id: parcelID))
        #expect(controller.groups.pendingCount == 0)
        #expect(controller.groups.pickedUp.count == 1)

        controller.selectSegment(.pickedUp)
        #expect(controller.dataSource.snapshot().sectionIdentifiers == [.pickedUp])

        let pickedUpIndexPath = try #require(controller.dataSource.indexPath(for: .parcel(parcelID)))
        let pickedUpSwipe = try #require(
            controller.makeTrailingSwipeActions(for: pickedUpIndexPath, isPickedUp: true)
        )
        #expect(pickedUpSwipe.actions.count == 2)
        #expect(pickedUpSwipe.performsFirstActionWithFullSwipe)
        #expect(pickedUpSwipe.actions[0].style == .normal)
        #expect(pickedUpSwipe.actions[1].style == .destructive)

        controller.handleSelection(of: .parcel(parcelID), sourceView: controller.view)
        #expect(env.clipboard.lastCopied == "4-2-1048")

        #expect(controller.restoreParcel(id: parcelID))
        #expect(controller.groups.pendingCount == 1)
        #expect(controller.groups.pickedUp.isEmpty)
        #expect(controller.dataSource.snapshot().sectionIdentifiers == [.empty])

        #expect(controller.deleteParcel(id: parcelID))
        #expect(try env.store.load().isEmpty)
    }

    @Test
    func visibleSectionHeaderCountRefreshesWhenParcelCountChanges() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let added = try env.store.add(
            [
                ParsedParcelDraft(pickupCode: "12-3-0001", channel: .station, stationLabel: "North Pickup Point"),
                ParsedParcelDraft(pickupCode: "12-3-0002", channel: .station, stationLabel: "North Pickup Point"),
            ],
            source: .pasted
        ).added
        try #require(added.count == 2)

        let controller = DashboardViewController(dependencies: env.dependencies)
        let nav = UINavigationController(rootViewController: controller)
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        controller.loadViewIfNeeded()
        controller.view.layoutIfNeeded()
        controller.collectionView.layoutIfNeeded()

        func visibleCounts() -> [Int] {
            controller.collectionView
                .indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader)
                .compactMap { indexPath in
                    (controller.collectionView.supplementaryView(
                        forElementKind: UICollectionView.elementKindSectionHeader,
                        at: indexPath
                    ) as? DashboardSectionHeaderView)?.displayedCount
                }
        }

        #expect(visibleCounts() == [2])
        #expect(controller.markParcelPickedUp(id: added[0].id))
        controller.collectionView.layoutIfNeeded()
        #expect(visibleCounts() == [1])
    }

    @Test
    func defersInitialLoadErrorAlertUntilViewAppearsInWindow() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        try FileManager.default.createDirectory(at: env.directoryURL, withIntermediateDirectories: true)
        try Data("{ invalid json".utf8).write(to: env.store.fileURL)

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()
        #expect(controller.pendingLoadErrorTitle != nil)
        #expect(controller.presentedViewController == nil)

        let nav = UINavigationController(rootViewController: controller)
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        nav.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        defer {
            nav.dismiss(animated: false)
            window.isHidden = true
        }

        #expect(controller.view.window != nil)
        if controller.pendingLoadErrorTitle != nil {
            controller.viewDidAppear(false)
        }
        #expect(controller.pendingLoadErrorTitle == nil)
        #expect((controller.presentedViewController ?? nav.presentedViewController) is UIAlertController)
    }

    @Test
    func refreshesAutomaticallyOnExternalParcelNotificationAndForegroundReturn() throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = DashboardViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()
        #expect(controller.parcels.isEmpty)

        // 1. In-process App Intent ingestion posts .toteParcelsDidChange -> immediate reload.
        _ = try AddParcelsFromTextIntent.ingest(
            text: "【Demo Station】凭取件码12-3-0000到站取件",
            into: env.store,
            notificationCenter: env.notificationCenter
        )
        #expect(controller.parcels.count == 1)
        #expect(controller.parcels.first?.pickupCode == "12-3-0000")

        // 2. Direct store write followed by willEnterForegroundNotification -> reload on foreground return.
        _ = try env.store.add(
            [ParsedParcelDraft(pickupCode: "05240000", channel: .locker)],
            source: .pasted
        )
        env.notificationCenter.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(controller.parcels.count == 2)
        #expect(controller.dataSource.snapshot().sectionIdentifiers.contains(.channel(.locker)))
    }

    @Test
    func pullToRefreshWithDelayedCabinetsPreservesConcurrentEditPickupDeleteAndAddsNewParcel() async throws {
        let token = "dash-delayed-sync-\(UUID().uuidString)"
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
                        #"{"code":1,"data":[{"take_code":"05240201","order_sn":"YT0000000000201","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240202","order_sn":"YT0000000000202","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240203","order_sn":"YT0000000000203","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240204","order_sn":"YT0000000000204","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0},{"take_code":"05240299","order_sn":"YT0000000000299","address":"STO","bind_mac":"MAC-A1","express_uids":"42","is_get":0,"is_open":0}]}"#.utf8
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
            .appendingPathComponent("ToteDashboardSyncTest-\(UUID().uuidString)", isDirectory: true)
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
                ParsedParcelDraft(pickupCode: "05240201", trackingNumber: "YT0000000000201", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240202", trackingNumber: "YT0000000000202", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240203", trackingNumber: "YT0000000000203", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240204", trackingNumber: "YT0000000000204", channel: .locker, stationLabel: "STO", lockerMAC: "MAC-A1", lockerSiteID: "42"),
            ],
            source: .synced
        ).added
        let editedParcel = seeded[0]
        let pickedUpParcel = seeded[1]
        let deletedParcel = seeded[2]
        let untouchedParcel = seeded[3]

        let controller = DashboardViewController(dependencies: dependencies)
        controller.loadViewIfNeeded()

        let syncTask = Task { await controller.syncYixiaojiIfSignedIn() }

        let didPauseAtCabinets = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let result = cabinetsStarted.wait(timeout: .now() + 5)
                continuation.resume(returning: result == .success)
            }
        }
        try #require(didPauseAtCabinets)

        // Interleave manual edit, pickup, and deletion while the cabinets list is still in flight.
        var renamed = editedParcel
        renamed.stationLabel = "Custom Locker Name"
        try store.update(renamed)
        #expect(controller.markParcelPickedUp(id: pickedUpParcel.id))
        #expect(controller.deleteParcel(id: deletedParcel.id))

        allowCabinetsToFinish.signal()
        let syncResult = await syncTask.value
        #expect(syncResult?.added.map(\.pickupCode) == ["05240299"])
        #expect(syncResult?.updated.map(\.id) == [untouchedParcel.id])
        #expect(syncResult?.markedPickedUpCount == 0)

        let persisted = try store.load()
        #expect(persisted.count == 4)

        let persistedEdited = try #require(persisted.first(where: { $0.id == editedParcel.id }))
        #expect(persistedEdited.isPending)
        #expect(persistedEdited.stationLabel == "Custom Locker Name")

        let persistedPickedUp = persisted.filter { $0.pickupCode == "05240202" }
        #expect(persistedPickedUp.count == 1)
        #expect(!persistedPickedUp[0].isPending)

        #expect(!persisted.contains(where: { $0.pickupCode == "05240203" }))

        let persistedUntouched = try #require(persisted.first(where: { $0.id == untouchedParcel.id }))
        #expect(persistedUntouched.isPending)
        #expect(persistedUntouched.stationLabel == "Sample Locker A1")

        let persistedNew = try #require(persisted.first(where: { $0.pickupCode == "05240299" }))
        #expect(persistedNew.isPending)
        #expect(persistedNew.stationLabel == "Sample Locker A1")
    }

    @Test
    func checkCirclePreventsDoubleTapAndCancelsDeferredActionOnReuse() async throws {
        let now = Date()
        let parcelA = Parcel(pickupCode: "1-1-1111", channel: .station, stationLabel: "Station A")
        let parcelB = Parcel(pickupCode: "2-2-2222", channel: .station, stationLabel: "Station B")

        // 1. Rapid double tap fires at most once.
        let doubleTapCell = ParcelListCell(frame: CGRect(x: 0, y: 0, width: 390, height: 70))
        var doubleTapFired: [String] = []
        doubleTapCell.configure(
            with: .init(parcel: parcelA, isNamedStationSection: true, isYixiaojiSmartLocker: false, isLastInSection: false, now: now),
            onUnlock: {},
            onPrimaryTrailingAction: { doubleTapFired.append("A") },
            customActions: []
        )
        let doubleTapControl = try #require(findCheckCircleControl(in: doubleTapCell.contentView))
        doubleTapControl.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(20))
        doubleTapControl.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(250))
        #expect(doubleTapFired == ["A"])

        // 2. Cell reuse within 140ms cancels the deferred completion so parcel B is never falsely triggered.
        let reuseCell = ParcelListCell(frame: CGRect(x: 0, y: 0, width: 390, height: 70))
        var reuseFired: [String] = []
        reuseCell.configure(
            with: .init(parcel: parcelA, isNamedStationSection: true, isYixiaojiSmartLocker: false, isLastInSection: false, now: now),
            onUnlock: {},
            onPrimaryTrailingAction: { reuseFired.append("A") },
            customActions: []
        )
        let reuseControl = try #require(findCheckCircleControl(in: reuseCell.contentView))
        reuseControl.sendActions(for: .touchUpInside)
        try await Task.sleep(for: .milliseconds(20))
        reuseCell.prepareForReuse()
        reuseCell.configure(
            with: .init(parcel: parcelB, isNamedStationSection: true, isYixiaojiSmartLocker: false, isLastInSection: false, now: now),
            onUnlock: {},
            onPrimaryTrailingAction: { reuseFired.append("B") },
            customActions: []
        )
        try await Task.sleep(for: .milliseconds(250))
        #expect(!reuseFired.contains("B"))
        if !UIAccessibility.isReduceMotionEnabled {
            #expect(reuseFired.isEmpty)
        }
    }

    private func findCheckCircleControl(in root: UIView) -> UIControl? {
        if let control = root as? UIControl,
           String(describing: type(of: control)).contains("CheckCircleButton")
        {
            return control
        }
        for subview in root.subviews {
            if let found = findCheckCircleControl(in: subview) {
                return found
            }
        }
        return nil
    }
}
