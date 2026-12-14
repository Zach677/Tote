@testable import App
import Core
import Foundation
import Testing
import UIKit

struct LockerUnlockViewControllerTests {
    @Test
    func lookupAutoMatchesCabinetPersistsBindingAndUnlocksWithExactMAC() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [ParsedParcelDraft(pickupCode: "05240000", channel: .locker)],
            source: .pasted
        ).added
        let parcel = try #require(added.first)

        env.yixiaoji.searchResultsByKeyword["05240000"] = [
            YixiaojiRemoteParcel(
                pickupCode: "05240000",
                trackingNumber: "YT0000000000000",
                cabinetName: "Sample Locker A1",
                cabinetMAC: "MAC-A1",
                siteID: "42"
            ),
        ]
        env.yixiaoji.cabinetsResult = .success([
            YixiaojiCabinet(id: "42", name: "Sample Locker A1", mac: "MAC-A1"),
            YixiaojiCabinet(id: "43", name: "Sample Locker B2", mac: "MAC-B2"),
        ])
        env.yixiaoji.unlockResult = .success(.opened(compartment: "19", message: "Door opened", orderSN: "ORD-19"))

        var updatedFromCallback: Parcel?
        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        controller.onParcelUpdated = { updatedFromCallback = $0 }
        controller.loadViewIfNeeded()

        await controller.performInitialLookup()

        #expect(controller.didAutoMatchCabinet)
        #expect(controller.selectedCabinetName == "Sample Locker A1")
        #expect(controller.selectedCabinetMAC == "MAC-A1")
        #expect(controller.selectedSiteID == "42")
        #expect(updatedFromCallback?.lockerMAC == "MAC-A1")
        #expect(try env.store.load().first?.lockerMAC == "MAC-A1")

        await controller.performUnlock()

        #expect(
            env.yixiaoji.unlockRequests == [
                FakeYixiaojiService.UnlockRequest(code: "05240000", cabinetMAC: "MAC-A1", siteID: "42"),
            ]
        )
        #expect(controller.unlockState == .opened(compartment: "19", message: "Door opened"))
    }

    @Test
    func manualCabinetChangePersistsSelectionAndHandlesPaymentRequiredAndFallback() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [ParsedParcelDraft(pickupCode: "05240001", channel: .locker)],
            source: .pasted
        ).added
        let parcel = try #require(added.first)

        let cabinetB = YixiaojiCabinet(id: "43", name: "Sample Locker B2", mac: "MAC-B2")
        env.yixiaoji.unlockResult = .success(
            .paymentRequired(message: "Overdue 2 days", amount: "1.0", overdueDays: "2")
        )

        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        controller.loadViewIfNeeded()
        controller.selectCabinet(cabinetB)

        #expect(controller.selectedCabinetName == "Sample Locker B2")
        #expect(controller.selectedCabinetMAC == "MAC-B2")
        #expect(controller.selectedSiteID == "43")
        #expect(env.yixiaoji.lastSelectedCabinet == cabinetB)

        await controller.performUnlock()
        #expect(
            controller.unlockState == .paymentRequired(
                message: "Overdue 2 days",
                amount: "1.0",
                overdueDays: "2"
            )
        )

        controller.copyCode()
        #expect(env.clipboard.lastCopied == "05240001")

        controller.openInSafari()
        #expect(env.launcher.openedURLs == [AppDependencies.yixiaojiWebFallbackURL])
    }

    @Test
    func loginViewControllerValidatesAndStoresSession() async {
        let env = TestEnvironment()
        defer { env.cleanup() }

        var signedInSession: YixiaojiSession?
        let controller = YixiaojiLoginViewController(dependencies: env.dependencies) { session in
            signedInSession = session
        }
        controller.loadViewIfNeeded()

        #expect(!controller.isSignInEnabled)
        controller.updateUsername("demo-user")
        #expect(!controller.isSignInEnabled)
        controller.updatePassword("secret-pass")
        #expect(controller.isSignInEnabled)

        env.yixiaoji.loginResult = .failure(YixiaojiAPIError.invalidCredentials("Wrong password"))
        #expect(await !controller.submitLogin())
        #expect(controller.errorMessage == "Wrong password")
        #expect(signedInSession == nil)

        let expectedSession = YixiaojiSession(uid: "1001", token: "token-123", username: "demo-user")
        env.yixiaoji.loginResult = .success(expectedSession)
        #expect(await controller.submitLogin())
        #expect(signedInSession == expectedSession)
        #expect(env.yixiaoji.currentSession == expectedSession)
    }

    @Test
    func lookupFallsBackToPendingParcelsAndMatchesLeadingZeroStrippedCode() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [ParsedParcelDraft(pickupCode: "05240000", channel: .locker)],
            source: .pasted
        ).added
        let parcel = try #require(added.first)

        // Keyword search returns empty, but pending list has integer-coerced code without leading zero
        env.yixiaoji.pendingParcelsResult = .success(
            YixiaojiPendingSyncBatch(
                parcels: [
                    YixiaojiRemoteParcel(
                        pickupCode: "5240000",
                        trackingNumber: "YT0000000000000",
                        cabinetName: "Sample Locker A1",
                        cabinetMAC: "MAC-A1",
                        siteID: "42"
                    ),
                ],
                isTruncated: false
            )
        )

        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        controller.loadViewIfNeeded()
        await controller.performInitialLookup()

        #expect(controller.didAutoMatchCabinet)
        #expect(controller.selectedCabinetName == "Sample Locker A1")
        #expect(controller.selectedCabinetMAC == "MAC-A1")
        #expect(controller.selectedSiteID == "42")
    }

    @Test
    func unlockIsFailClosedWithoutCabinetIgnoresMismatchedSingleResultAndPreservesManualChoice() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [ParsedParcelDraft(pickupCode: "05240000", channel: .locker)],
            source: .pasted
        ).added
        let parcel = try #require(added.first)

        // Single search result has a DIFFERENT pickup code -> must NOT match or persist!
        env.yixiaoji.searchResultsByKeyword["05240000"] = [
            YixiaojiRemoteParcel(
                pickupCode: "99999999",
                cabinetName: "Wrong Locker",
                cabinetMAC: "MAC-WRONG",
                siteID: "99"
            ),
        ]

        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        controller.loadViewIfNeeded()
        await controller.performInitialLookup()

        #expect(!controller.didAutoMatchCabinet)
        #expect(!controller.hasExplicitCabinetTarget)
        #expect(!controller.canUnlock)
        #expect(!controller.primaryButton.isEnabled)

        await controller.performUnlock()
        #expect(env.yixiaoji.unlockRequests.isEmpty)

        // Manual cabinet selection during an in-flight lookup must NOT be overwritten.
        let manualCabinet = YixiaojiCabinet(id: "43", name: "Sample Locker B2", mac: "MAC-B2")
        env.yixiaoji.searchResultsByKeyword["05240000"] = [
            YixiaojiRemoteParcel(
                pickupCode: "05240000",
                cabinetName: "Sample Locker A1",
                cabinetMAC: "MAC-A1",
                siteID: "42"
            ),
        ]
        env.yixiaoji.searchDelay = .milliseconds(50)

        let raceController = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        raceController.loadViewIfNeeded()
        let lookupTask = Task {
            await raceController.performInitialLookup()
        }
        try await Task.sleep(for: .milliseconds(10))
        raceController.selectCabinet(manualCabinet)
        await lookupTask.value

        #expect(raceController.selectedCabinetName == "Sample Locker B2")
        #expect(raceController.selectedCabinetMAC == "MAC-B2")
        #expect(raceController.selectedSiteID == "43")
        #expect(raceController.canUnlock)

        // Unconfirmed unlock transitions to .unconfirmed warning state.
        env.yixiaoji.unlockResult = .failure(
            YixiaojiAPIError.unlockUnconfirmed(message: "Timeout checking status", orderSN: "ORD-99")
        )
        await raceController.performUnlock()
        #expect(raceController.unlockState == .unconfirmed(message: "Timeout checking status"))
    }

    @Test
    func locksPresentationWhileUnlockingMarksLastUsedCabinetAndGuardsOverlappingLookups() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [ParsedParcelDraft(pickupCode: "05240000", channel: .locker)],
            source: .pasted
        ).added
        let parcel = try #require(added.first)

        let lastCabinet = YixiaojiCabinet(id: "43", name: "Sample Locker B2", mac: "MAC-B2")
        env.yixiaoji.lastSelectedCabinet = lastCabinet
        env.yixiaoji.cabinetsResult = .success([lastCabinet])
        env.yixiaoji.searchDelay = .milliseconds(40)

        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        let nav = UINavigationController(rootViewController: controller)
        controller.loadViewIfNeeded()

        // Start lookup 1, cancel it while starting lookup 2; lookup 1's defer must NOT clear loading for lookup 2.
        let firstLookup = Task { await controller.performInitialLookup() }
        try await Task.sleep(for: .milliseconds(5))
        firstLookup.cancel()
        let secondLookup = Task { await controller.performInitialLookup() }
        await firstLookup.value
        #expect(controller.isLoadingCabinets)
        await secondLookup.value

        #expect(!controller.isLoadingCabinets)
        #expect(controller.isUsingLastSelectedCabinet)
        #expect(controller.selectedCabinetMAC == "MAC-B2")

        // Selecting explicitly clears the last-used indicator.
        controller.selectCabinet(lastCabinet)
        #expect(!controller.isUsingLastSelectedCabinet)

        // While unlocking, modal dismissal and close button are locked.
        env.yixiaoji.unlockDelay = .milliseconds(40)
        env.yixiaoji.unlockResult = .success(.opened(compartment: "07", message: "Opened", orderSN: "ORD-07"))
        let unlockTask = Task { await controller.performUnlock() }
        try await Task.sleep(for: .milliseconds(10))
        #expect(controller.unlockState == .unlocking)
        #expect(controller.isModalInPresentation)
        #expect(nav.isModalInPresentation)
        #expect(controller.navigationItem.leftBarButtonItem?.isEnabled == false)

        await unlockTask.value
        #expect(!controller.isModalInPresentation)
        #expect(!nav.isModalInPresentation)
        #expect(controller.navigationItem.leftBarButtonItem?.isEnabled == true)
        #expect(controller.unlockState == .opened(compartment: "07", message: "Opened"))
    }

    @Test
    func reconcilesStoredSTOLabelPreservingUnlockTargetAndNoteAndFailsClosedWhenUnverified() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let added = try env.store.add(
            [
                ParsedParcelDraft(
                    pickupCode: "05240010",
                    trackingNumber: "YT0000000000010",
                    channel: .locker,
                    stationLabel: "STO",
                    note: "Keep My Note",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
            ],
            source: .synced
        ).added
        let storedParcel = try #require(added.first)

        // Compare unlock target before vs after label reconciliation.
        env.yixiaoji.unlockResult = .success(.opened(compartment: "03", message: "Opened", orderSN: "ORD-03"))
        env.yixiaoji.cabinetsResult = .success([])
        let beforeController = LockerUnlockViewController(parcel: storedParcel, dependencies: env.dependencies)
        beforeController.loadViewIfNeeded()
        await beforeController.performInitialLookup()
        // Empty cabinet list means name could not be verified — must not falsely claim verified.
        #expect(!beforeController.isCabinetNameVerified)
        #expect(beforeController.selectedCabinetName == "STO")
        #expect(beforeController.selectedCabinetMAC == "MAC-A1")
        #expect(beforeController.selectedSiteID == "42")
        await beforeController.performUnlock()
        let beforeUnlockRequest = try #require(env.yixiaoji.unlockRequests.last)

        // Now provide the real cabinet list and verify STO heals to real cabinet name without altering target or note.
        env.yixiaoji.cabinetsResult = .success([
            YixiaojiCabinet(id: "42", name: "Sample Locker A1", mac: "MAC-A1"),
            YixiaojiCabinet(id: "43", name: "Sample Locker B2", mac: "MAC-B2"),
        ])

        var callbackParcel: Parcel?
        let afterController = LockerUnlockViewController(parcel: storedParcel, dependencies: env.dependencies)
        afterController.onParcelUpdated = { callbackParcel = $0 }
        afterController.loadViewIfNeeded()
        await afterController.performInitialLookup()

        #expect(afterController.isCabinetNameVerified)
        #expect(afterController.selectedCabinetName == "Sample Locker A1")
        #expect(afterController.selectedCabinetMAC == "MAC-A1")
        #expect(afterController.selectedSiteID == "42")
        #expect(callbackParcel?.stationLabel == "Sample Locker A1")
        #expect(callbackParcel?.note == "Keep My Note")
        let persisted = try #require(try env.store.load().first(where: { $0.id == storedParcel.id }))
        #expect(persisted.stationLabel == "Sample Locker A1")
        #expect(persisted.lockerMAC == "MAC-A1")
        #expect(persisted.lockerSiteID == "42")
        #expect(persisted.note == "Keep My Note")

        await afterController.performUnlock()
        let afterUnlockRequest = try #require(env.yixiaoji.unlockRequests.last)
        #expect(afterUnlockRequest == beforeUnlockRequest)
        #expect(
            afterUnlockRequest == FakeYixiaojiService.UnlockRequest(
                code: "05240010",
                cabinetMAC: "MAC-A1",
                siteID: "42"
            )
        )
    }

    @Test
    func lateCabinetsResultGuardsManualSwitchNoteEditPickedUpDeletionAndAmbiguousSearch() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let cabinetA = YixiaojiCabinet(id: "42", name: "Sample Locker A1", mac: "MAC-A1")
        let cabinetB = YixiaojiCabinet(id: "43", name: "Sample Locker B2", mac: "MAC-B2")
        env.yixiaoji.cabinetsResult = .success([cabinetA, cabinetB])
        env.yixiaoji.cabinetsDelay = .milliseconds(50)

        // 1. User manually switches cabinet while cabinets list is in flight -> late result must not overwrite.
        let p1 = try #require(
            try env.store.add(
                [
                    ParsedParcelDraft(
                        pickupCode: "05240011",
                        channel: .locker,
                        stationLabel: "STO",
                        lockerMAC: "MAC-A1",
                        lockerSiteID: "42"
                    ),
                ],
                source: .synced
            ).added.first
        )
        let switchController = LockerUnlockViewController(parcel: p1, dependencies: env.dependencies)
        switchController.loadViewIfNeeded()
        let switchTask = Task { await switchController.performInitialLookup() }
        try await Task.sleep(for: .milliseconds(10))
        switchController.selectCabinet(cabinetB)
        await switchTask.value
        #expect(switchController.selectedCabinetName == "Sample Locker B2")
        #expect(switchController.selectedCabinetMAC == "MAC-B2")
        #expect(switchController.selectedSiteID == "43")
        let persistedP1 = try #require(try env.store.load().first(where: { $0.id == p1.id }))
        #expect(persistedP1.stationLabel == "Sample Locker B2")
        #expect(persistedP1.lockerMAC == "MAC-B2")

        // 2. Concurrent note edit before late cabinets resolve -> label heals and new note is preserved.
        let p2 = try #require(
            try env.store.add(
                [
                    ParsedParcelDraft(
                        pickupCode: "05240012",
                        channel: .locker,
                        stationLabel: "STO",
                        note: "Old Note",
                        lockerMAC: "MAC-A1",
                        lockerSiteID: "42"
                    ),
                ],
                source: .synced
            ).added.first
        )
        let noteController = LockerUnlockViewController(parcel: p2, dependencies: env.dependencies)
        noteController.loadViewIfNeeded()
        let noteTask = Task { await noteController.performInitialLookup() }
        try await Task.sleep(for: .milliseconds(10))
        var editedP2 = p2
        editedP2.note = "Fresh Note"
        try env.store.update(editedP2)
        await noteTask.value
        let persistedP2 = try #require(try env.store.load().first(where: { $0.id == p2.id }))
        #expect(persistedP2.stationLabel == "Sample Locker A1")
        #expect(persistedP2.note == "Fresh Note")

        // 3. Parcel marked picked up mid-flight -> late cabinets resolve must not mutate it.
        let p3 = try #require(
            try env.store.add(
                [
                    ParsedParcelDraft(
                        pickupCode: "05240013",
                        channel: .locker,
                        stationLabel: "STO",
                        lockerMAC: "MAC-A1",
                        lockerSiteID: "42"
                    ),
                ],
                source: .synced
            ).added.first
        )
        let pickedController = LockerUnlockViewController(parcel: p3, dependencies: env.dependencies)
        pickedController.loadViewIfNeeded()
        let pickedTask = Task { await pickedController.performInitialLookup() }
        try await Task.sleep(for: .milliseconds(10))
        try env.store.markPickedUp(id: p3.id)
        await pickedTask.value
        let persistedP3 = try #require(try env.store.load().first(where: { $0.id == p3.id }))
        #expect(!persistedP3.isPending)
        #expect(persistedP3.stationLabel == "STO")

        // 4. Parcel deleted mid-flight -> late cabinets resolve must not recreate it.
        let p4 = try #require(
            try env.store.add(
                [
                    ParsedParcelDraft(
                        pickupCode: "05240014",
                        channel: .locker,
                        stationLabel: "STO",
                        lockerMAC: "MAC-A1",
                        lockerSiteID: "42"
                    ),
                ],
                source: .synced
            ).added.first
        )
        let deletedController = LockerUnlockViewController(parcel: p4, dependencies: env.dependencies)
        deletedController.loadViewIfNeeded()
        let deletedTask = Task { await deletedController.performInitialLookup() }
        try await Task.sleep(for: .milliseconds(10))
        try env.store.delete(id: p4.id)
        await deletedTask.value
        #expect(try env.store.load().contains(where: { $0.id == p4.id }) == false)

        // 5. Same pickup code returning two conflicting cabinets fails closed (no auto-match).
        env.yixiaoji.cabinetsDelay = nil
        env.yixiaoji.lastSelectedCabinet = nil
        let p5 = try #require(
            try env.store.add(
                [ParsedParcelDraft(pickupCode: "05240015", channel: .locker)],
                source: .pasted
            ).added.first
        )
        env.yixiaoji.searchResultsByKeyword["05240015"] = [
            YixiaojiRemoteParcel(pickupCode: "05240015", cabinetMAC: "MAC-A1", siteID: "42"),
            YixiaojiRemoteParcel(pickupCode: "05240015", cabinetMAC: "MAC-B2", siteID: "43"),
        ]
        let conflictController = LockerUnlockViewController(parcel: p5, dependencies: env.dependencies)
        conflictController.loadViewIfNeeded()
        await conflictController.performInitialLookup()
        #expect(!conflictController.didAutoMatchCabinet)
        #expect(!conflictController.hasExplicitCabinetTarget)
        #expect(!conflictController.canUnlock)
    }

    @Test
    func siteIDOnlyParcelRejectsDisjointMACOnlySameCodeCandidateInPersistenceAndUnlockClient() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let storedParcel = try #require(
            try env.store.add(
                [
                    ParsedParcelDraft(
                        pickupCode: "05240042",
                        channel: .locker,
                        stationLabel: "STO",
                        note: "Keep Note",
                        lockerMAC: "",
                        lockerSiteID: "42"
                    ),
                ],
                source: .synced
            ).added.first
        )

        // Same pickup code, but candidate carries ONLY an unverified MAC and no matching siteID.
        env.yixiaoji.searchResultsByKeyword["05240042"] = [
            YixiaojiRemoteParcel(
                pickupCode: "05240042",
                cabinetName: "Unverified Locker X",
                cabinetMAC: "MAC-UNVERIFIED",
                siteID: ""
            ),
        ]
        env.yixiaoji.pendingParcelsResult = .success(
            YixiaojiPendingSyncBatch(
                parcels: [
                    YixiaojiRemoteParcel(
                        pickupCode: "05240042",
                        cabinetName: "Unverified Locker Y",
                        cabinetMAC: "MAC-UNVERIFIED-2",
                        siteID: ""
                    ),
                ],
                isTruncated: false
            )
        )
        env.yixiaoji.cabinetsResult = .success([])

        let controller = LockerUnlockViewController(parcel: storedParcel, dependencies: env.dependencies)
        controller.loadViewIfNeeded()
        await controller.performInitialLookup()

        #expect(!controller.didAutoMatchCabinet)
        #expect(controller.selectedCabinetMAC.isEmpty)
        #expect(controller.selectedSiteID == "42")
        #expect(controller.selectedCabinetName == "STO")
        #expect(!controller.isCabinetNameVerified)

        let reloadedWithoutCabinets = try #require(try env.store.load().first(where: { $0.id == storedParcel.id }))
        #expect(reloadedWithoutCabinets.lockerMAC.isEmpty)
        #expect(reloadedWithoutCabinets.lockerSiteID == "42")
        #expect(reloadedWithoutCabinets.stationLabel == "STO")
        #expect(reloadedWithoutCabinets.note == "Keep Note")

        await controller.performUnlock()
        #expect(
            env.yixiaoji.unlockRequests == [
                FakeYixiaojiService.UnlockRequest(code: "05240042", cabinetMAC: nil, siteID: "42"),
            ]
        )

        // Even when the authoritative cabinets list uniquely resolves siteID 42's name,
        // the unverified MAC from search must still never be persisted or sent to unlock.
        env.yixiaoji.cabinetsResult = .success([
            YixiaojiCabinet(id: "42", name: "Sample Locker A1", mac: "MAC-REAL-42"),
        ])

        let verifiedController = LockerUnlockViewController(parcel: reloadedWithoutCabinets, dependencies: env.dependencies)
        verifiedController.loadViewIfNeeded()
        await verifiedController.performInitialLookup()

        #expect(verifiedController.selectedCabinetMAC.isEmpty)
        #expect(verifiedController.selectedSiteID == "42")
        #expect(verifiedController.selectedCabinetName == "Sample Locker A1")
        #expect(verifiedController.isCabinetNameVerified)

        let reloadedVerified = try #require(try env.store.load().first(where: { $0.id == storedParcel.id }))
        #expect(reloadedVerified.lockerMAC.isEmpty)
        #expect(reloadedVerified.lockerSiteID == "42")
        #expect(reloadedVerified.stationLabel == "Sample Locker A1")
        #expect(reloadedVerified.note == "Keep Note")

        await verifiedController.performUnlock()
        #expect(
            env.yixiaoji.unlockRequests == [
                FakeYixiaojiService.UnlockRequest(code: "05240042", cabinetMAC: nil, siteID: "42"),
                FakeYixiaojiService.UnlockRequest(code: "05240042", cabinetMAC: nil, siteID: "42"),
            ]
        )
    }

    @Test
    func editingCodeOrRouteCancelsInFlightLookupAndCleansStaleLockerTarget() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let parcel = try #require(
            try env.store.syncSyncedParcels([
                ParsedParcelDraft(
                    pickupCode: "884210",
                    channel: .locker,
                    stationLabel: "Sample Locker A1",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
            ]).added.first
        )

        env.yixiaoji.searchDelay = .milliseconds(60)
        env.yixiaoji.searchResultsByKeyword["884210"] = [
            YixiaojiRemoteParcel(pickupCode: "884210", cabinetName: "Sample Locker A1", cabinetMAC: "MAC-A1", siteID: "42"),
        ]

        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        let inFlight = Task { await controller.performInitialLookup() }
        try await Task.sleep(for: .milliseconds(10))

        // Change direction to .outbound while lookup is in flight -> cleans target and exits Yixiaoji route.
        let editedDraft = ParsedParcelDraft(
            id: parcel.id,
            direction: .outbound,
            pickupCode: "TH-9048",
            channel: .station,
            stationLabel: "Maple Rd Return Point"
        )
        let staysInSmartLocker = controller.applyEditedDraft(editedDraft)
        await inFlight.value

        #expect(!staysInSmartLocker)
        let persisted = try #require(try env.store.load().first { $0.id == parcel.id })
        #expect(persisted.direction == .outbound)
        #expect(persisted.channel == .station)
        #expect(persisted.source == .manual)
        #expect(persisted.lockerMAC.isEmpty)
        #expect(persisted.lockerSiteID.isEmpty)
    }

    @Test
    func cancelingEditDuringInFlightLookupResumesLookupOnReturn() async throws {
        let session = YixiaojiSession(uid: "1001", token: "demo-token", username: "demo")
        let env = TestEnvironment(yixiaojiSession: session)
        defer { env.cleanup() }

        let parcel = try #require(
            try env.store.add(
                [ParsedParcelDraft(pickupCode: "05240088", channel: .locker)],
                source: .pasted
            ).added.first
        )
        env.yixiaoji.searchDelay = .milliseconds(80)
        env.yixiaoji.cabinetsDelay = .milliseconds(40)
        env.yixiaoji.searchResultsByKeyword["05240088"] = [
            YixiaojiRemoteParcel(
                pickupCode: "05240088",
                cabinetName: "Sample Locker A1",
                cabinetMAC: "MAC-A1",
                siteID: "42"
            ),
        ]
        env.yixiaoji.cabinetsResult = .success([
            YixiaojiCabinet(id: "42", name: "Sample Locker A1", mac: "MAC-A1"),
        ])

        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        let nav = UINavigationController(rootViewController: controller)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        // Wait until initial lookup has entered loading state.
        let loadStartDeadline = ContinuousClock.now + .seconds(1)
        while !controller.isLoadingCabinets, ContinuousClock.now < loadStartDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.isLoadingCabinets)

        // Enter Edit while lookup is in flight, then pop back without saving.
        controller.pushEditParcel()
        #expect(!controller.isLoadingCabinets)
        #expect(controller.availableCabinets.isEmpty)

        nav.popViewController(animated: false)
        controller.viewWillAppear(false)

        let resumeDeadline = ContinuousClock.now + .seconds(2)
        while controller.availableCabinets.isEmpty, ContinuousClock.now < resumeDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let finishDeadline = ContinuousClock.now + .seconds(1)
        while controller.isLoadingCabinets, ContinuousClock.now < finishDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(controller.availableCabinets.count == 1)
        #expect(!controller.cabinetPickerButton.isHidden)
        #expect(controller.hasExplicitCabinetTarget)
        #expect(controller.canUnlock)
        #expect(controller.primaryButton.isEnabled)
    }

    @Test
    func notSignedInLockerSheetDeduplicatesCabinetNameAndHint() {
        let env = TestEnvironment(yixiaojiSession: nil)
        defer { env.cleanup() }

        let parcel = Parcel(
            pickupCode: "84920317",
            channel: .locker,
            stationLabel: "云杉园 3号柜",
            source: .synced
        )
        let controller = LockerUnlockViewController(parcel: parcel, dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        #expect(controller.codeEyebrowLabel.isHidden)
        #expect(!(controller.codeMetaLabel.attributedText?.string.contains("云杉园 3号柜") ?? false))
        #expect(controller.cabinetValueLabel.text == "云杉园 3号柜")
        #expect(controller.cabinetStatusLabel.text == String(localized: "Sign in to open lockers directly"))
        #expect(!controller.stageView.isHidden)
        #expect(controller.stageTitleLabel.text == String(localized: "Yixiaoji Not Signed In"))
        #expect(controller.stageMessageLabel.isHidden)
    }
}
