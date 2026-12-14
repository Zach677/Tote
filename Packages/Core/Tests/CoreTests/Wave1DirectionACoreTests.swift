import Core
import Foundation
import Testing

@Suite("Wave 1 Direction A Core")
struct Wave1DirectionACoreTests {
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("tote-wave1-core-tests-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: - Legacy 100.0 (1) JSON Compatibility

    @Test("Decodes legacy 100.0 (1) parcels.json without direction key as .pickup")
    func legacyJSONDecodesWithoutDirectionKey() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let parcelID = UUID()
        let legacyJSON = """
        {
          "parcels" : [
            {
              "channel" : "station",
              "createdAt" : "2026-12-10T08:00:00.000Z",
              "id" : "\(parcelID.uuidString)",
              "lockerMAC" : "",
              "lockerSiteID" : "",
              "note" : "West shelf",
              "pickupCode" : "3-2-1048",
              "source" : "pasted",
              "stationLabel" : "星河路菜鸟驿站",
              "status" : {
                "pending" : {

                }
              },
              "trackingNumber" : "YT202600008812",
              "updatedAt" : "2026-12-10T08:00:00.000Z"
            }
          ],
          "schemaVersion" : 1
        }
        """

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ParcelStore(directoryURL: dir)
        try Data(legacyJSON.utf8).write(to: store.fileURL)

        let loaded = try store.load()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == parcelID)
        #expect(loaded[0].direction == .pickup)
        #expect(loaded[0].pickupCode == "3-2-1048")
    }

    @Test("Fails closed on invalid direction string in parcels.json")
    func invalidDirectionValueFailsClosed() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let parcelID = UUID()
        let badJSON = """
        {
          "parcels" : [
            {
              "channel" : "station",
              "createdAt" : "2026-12-10T08:00:00.000Z",
              "direction" : "unknown_mode",
              "id" : "\(parcelID.uuidString)",
              "lockerMAC" : "",
              "lockerSiteID" : "",
              "note" : "",
              "pickupCode" : "3-2-1048",
              "source" : "pasted",
              "stationLabel" : "",
              "status" : { "pending" : {} },
              "trackingNumber" : "",
              "updatedAt" : "2026-12-10T08:00:00.000Z"
            }
          ],
          "schemaVersion" : 1
        }
        """

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ParcelStore(directoryURL: dir)
        try Data(badJSON.utf8).write(to: store.fileURL)

        #expect(throws: ParcelStoreError.self) {
            _ = try store.load()
        }
    }

    // MARK: - B1: Single-source editable field updates & locker target cleanup

    @Test("updateEditableFields keeps locker binding only when pickupCode, channel, and direction stay unchanged")
    func updateEditableFieldsCleansStaleLockerTarget() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_710_000_000)
        let t1 = Date(timeIntervalSince1970: 1_710_001_000)
        let store = ParcelStore(directoryURL: dir, now: { t0 })

        let syncResult = try store.syncSyncedParcels([
            ParsedParcelDraft(
                direction: .pickup,
                pickupCode: "884210",
                trackingNumber: "SF1000200030",
                channel: .locker,
                stationLabel: "云杉园 3号柜",
                lockerMAC: "AA:BB:CC:DD",
                lockerSiteID: "42"
            ),
        ])
        let original = try #require(syncResult.added.first)
        #expect(original.source == .synced)
        #expect(original.lockerMAC == "AA:BB:CC:DD")

        let editStore = ParcelStore(directoryURL: dir, now: { t1 })

        // Editing note/station while keeping .locker + .pickup + same pickupCode preserves binding & synced source.
        let noteEdit = try editStore.updateEditableFields(
            id: original.id,
            direction: .pickup,
            channel: .locker,
            pickupCode: "884210",
            trackingNumber: "SF1000200030",
            stationLabel: "云杉园 3号柜（东）",
            note: "Fragile"
        )
        #expect(noteEdit.updated.source == .synced)
        #expect(noteEdit.updated.lockerMAC == "AA:BB:CC:DD")
        #expect(noteEdit.updated.lockerSiteID == "42")

        // Changing pickupCode clears lockerMAC/siteID and downgrades .synced -> .manual (B1).
        let codeEdit = try editStore.updateEditableFields(
            id: original.id,
            direction: .pickup,
            channel: .locker,
            pickupCode: "991122",
            trackingNumber: "SF1000200030",
            stationLabel: "云杉园 3号柜",
            note: ""
        )
        #expect(codeEdit.updated.source == .manual)
        #expect(codeEdit.updated.lockerMAC.isEmpty)
        #expect(codeEdit.updated.lockerSiteID.isEmpty)

        // Switching channel to .station or direction to .outbound also clears locker target & synced source.
        let sync2 = try store.syncSyncedParcels([
            ParsedParcelDraft(
                direction: .pickup,
                pickupCode: "776655",
                channel: .locker,
                stationLabel: "云杉园 3号柜",
                lockerMAC: "11:22:33:44",
                lockerSiteID: "99"
            ),
        ])
        let synced2 = try #require(sync2.added.first)
        let outboundEdit = try editStore.updateEditableFields(
            id: synced2.id,
            direction: .outbound,
            channel: .station,
            pickupCode: "776655",
            trackingNumber: "",
            stationLabel: "枫林路兔喜退货点",
            note: ""
        )
        #expect(outboundEdit.updated.direction == .outbound)
        #expect(outboundEdit.updated.channel == .station)
        #expect(outboundEdit.updated.source == .manual)
        #expect(outboundEdit.updated.lockerMAC.isEmpty)
        #expect(outboundEdit.updated.lockerSiteID.isEmpty)

        // An .outbound or non-.locker record carrying stale lockerMAC/siteID must NOT preserve it
        // when switched back to .pickup + .locker with the same pickupCode.
        let staleOutbound = try #require(
            try store.add(
                [
                    ParsedParcelDraft(
                        direction: .outbound,
                        pickupCode: "778899",
                        channel: .locker,
                        stationLabel: "旧退货柜",
                        lockerMAC: "STALE-MAC",
                        lockerSiteID: "99"
                    ),
                ],
                source: .pasted
            ).added.first
        )
        let switchedToPickup = try editStore.updateEditableFields(
            id: staleOutbound.id,
            direction: .pickup,
            channel: .locker,
            pickupCode: "778899",
            trackingNumber: "",
            stationLabel: "旧退货柜",
            note: ""
        ).updated
        #expect(switchedToPickup.direction == .pickup)
        #expect(switchedToPickup.channel == .locker)
        #expect(switchedToPickup.lockerMAC.isEmpty)
        #expect(switchedToPickup.lockerSiteID.isEmpty)
    }

    // MARK: - B2: Outbound direction persistence, sync isolation, and deduplication

    @Test("Preserves .outbound direction across add, update, reconcileStationLabel, and Yixiaoji sync")
    func outboundDirectionIsolationAcrossStoreAndSync() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_710_000_000)
        let store = ParcelStore(directoryURL: dir, now: { t0 })

        let outboundDraft = ParsedParcelDraft(
            direction: .outbound,
            pickupCode: "TH-9048",
            trackingNumber: "YT202600008812",
            channel: .locker,
            stationLabel: "枫林路兔喜退货点",
            lockerMAC: "OLD-MAC",
            lockerSiteID: "12"
        )
        let added = try store.add([outboundDraft], source: .pasted)
        let outboundParcel = try #require(added.added.first)
        #expect(outboundParcel.direction == .outbound)

        // update(_:) preserves direction through trimmed()
        var modified = outboundParcel
        modified.note = "Return parcel"
        let updatedList = try store.update(modified)
        #expect(updatedList[0].direction == .outbound)

        // reconcileStationLabel must ignore .outbound parcels
        let reconciled = try store.reconcileStationLabel(
            id: outboundParcel.id,
            expectedStationLabel: "枫林路兔喜退货点",
            expectedLockerMAC: "OLD-MAC",
            expectedLockerSiteID: "12",
            resolvedLabel: "云杉园 3号柜"
        )
        #expect(reconciled == nil)

        // Yixiaoji sync with the same tracking number must NOT match or overwrite the .outbound parcel
        let remotePickup = ParsedParcelDraft(
            direction: .pickup,
            pickupCode: "84920317",
            trackingNumber: "YT202600008812",
            channel: .locker,
            stationLabel: "云杉园 3号柜",
            lockerMAC: "AA:BB:CC:DD",
            lockerSiteID: "42"
        )
        let syncResult = try store.syncSyncedParcels(
            [remotePickup],
            markMissingSyncedLockerParcelsPickedUp: true
        )
        #expect(syncResult.added.count == 1)
        #expect(syncResult.markedPickedUpCount == 0)

        let all = try store.load()
        #expect(all.count == 2)
        let reloadedOutbound = try #require(all.first { $0.id == outboundParcel.id })
        #expect(reloadedOutbound.direction == .outbound)
        #expect(reloadedOutbound.pickupCode == "TH-9048")
        #expect(reloadedOutbound.isPending)
    }

    @Test("ParcelDeduplicator isolates pickup and outbound with same tracking/code while allowing safe tracking-only upgrade")
    func deduplicatorDirectionRules() {
        let deduplicator = ParcelDeduplicator()
        let existingPickup = Parcel(
            direction: .pickup,
            pickupCode: "3-2-1048",
            trackingNumber: "YT202600008812",
            channel: .station
        )
        let outboundSameTracking = ParsedParcelDraft(
            direction: .outbound,
            pickupCode: "TH-9048",
            trackingNumber: "YT202600008812",
            channel: .station
        )
        #expect(deduplicator.classify(outboundSameTracking, against: [existingPickup]) == .new)

        let trackingOnly = Parcel(
            direction: .pickup,
            trackingNumber: "SF1000200030",
            channel: .sfExpress,
            source: .pasted
        )
        let outboundUpgrade = ParsedParcelDraft(
            direction: .outbound,
            pickupCode: "TH-9048",
            trackingNumber: "SF1000200030",
            channel: .station
        )
        #expect(
            deduplicator.classify(outboundUpgrade, against: [trackingOnly])
                == .upgradeTrackingOnly(existingID: trackingOnly.id)
        )
        let merged = deduplicator.merge(outboundUpgrade, into: trackingOnly, updatedAt: Date())
        #expect(merged.direction == .outbound)
        #expect(merged.pickupCode == "TH-9048")
    }

    // MARK: - S2: Dynamic retention policy, restoreStatus, and restoreDeleted

    @Test("Dynamic retention policy supports forever, prune counting, restoreStatus, and restoreDeleted")
    func retentionPolicyAndUndoOperations() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let day: TimeInterval = 86400
        let nowDate = Date(timeIntervalSince1970: 1_720_000_000)
        let oldDate = nowDate.addingTimeInterval(-15 * day)

        let seedStore = ParcelStore(directoryURL: dir, retentionDaysProvider: { nil }, now: { oldDate })
        let added = try seedStore.add([
            ParsedParcelDraft(pickupCode: "3-2-1048", channel: .station),
        ], source: .pasted)
        let parcel = try #require(added.added.first)
        _ = try seedStore.markPickedUp(id: parcel.id)

        // Forever retention keeps 15-day-old picked-up record.
        let foreverStore = ParcelStore(directoryURL: dir, retentionDaysProvider: { nil }, now: { nowDate })
        #expect(try foreverStore.load().count == 1)

        // Counting prune for 7-day policy reports 1 without modifying disk.
        #expect(try foreverStore.countPickedUpParcelsPruned(by: .sevenDays) == 1)
        #expect(try foreverStore.countPickedUpParcelsPruned(by: .thirtyDays) == 0)
        #expect(try foreverStore.load().count == 1)

        // Restore to pending then undo back to original pickedUp timestamp via restoreStatus.
        _ = try foreverStore.restoreToPending(id: parcel.id)
        let afterUndoRestore = try foreverStore.restoreStatus(id: parcel.id, status: .pickedUp(at: oldDate))
        #expect(afterUndoRestore.count == 1)
        #expect(afterUndoRestore[0].status == .pickedUp(at: oldDate))

        // Delete and restoreDeleted preserves full parcel identity and is idempotent.
        let savedCopy = afterUndoRestore[0]
        _ = try foreverStore.delete(id: parcel.id)
        #expect(try foreverStore.load().isEmpty)

        let restored = try foreverStore.restoreDeleted(savedCopy)
        #expect(restored.count == 1)
        #expect(restored[0].id == savedCopy.id)
        #expect(restored[0].status == .pickedUp(at: oldDate))

        // Calling restoreDeleted twice does not create duplicate IDs.
        let restoredAgain = try foreverStore.restoreDeleted(savedCopy)
        #expect(restoredAgain.count == 1)

        // Under 7-day policy, restoring a 15-day-old picked-up parcel is consistent with load().
        let shortStore = ParcelStore(directoryURL: dir, retentionDaysProvider: { 7 }, now: { nowDate })
        #expect(try shortStore.load().isEmpty)
        let restoredExpired = try shortStore.restoreDeleted(savedCopy)
        #expect(restoredExpired.isEmpty)
    }

    // MARK: - Optical Formatter & Single-Source Routing

    @Test("PickupCodeDisplayFormatter formats 8-digit codes as 4+4 and splits optical highlight")
    func opticalFormatterRules() {
        #expect(PickupCodeDisplayFormatter.formattedDisplayCode("84920317") == "8492 0317")
        #expect(PickupCodeDisplayFormatter.formattedDisplayCode("3-2-1048") == "3-2-1048")
        #expect(PickupCodeDisplayFormatter.formattedDisplayCode("TH-9048") == "TH-9048")

        #expect(PickupCodeDisplayFormatter.split("0529") == .init(prefix: "", highlight: "0529"))
        #expect(PickupCodeDisplayFormatter.split("3-2-1048") == .init(prefix: "3-2-", highlight: "1048"))
        #expect(PickupCodeDisplayFormatter.split("8492 0317") == .init(prefix: "8492 ", highlight: "0317"))
        #expect(PickupCodeDisplayFormatter.split("TH-9048") == .init(prefix: "TH-", highlight: "9048"))
        #expect(PickupCodeDisplayFormatter.split("12-3-00412") == .init(prefix: "12-3-", highlight: "00412"))
        #expect(PickupCodeDisplayFormatter.split("SF-12345678") == .init(prefix: "SF-1234", highlight: "5678"))
        #expect(PickupCodeDisplayFormatter.split("YT202600008812") == .init(prefix: "YT20260000", highlight: "8812"))

        let coded = Parcel(pickupCode: "84920317", channel: .locker)
        let trackingOnly = Parcel(trackingNumber: "YT202600008812", channel: .other)
        #expect(PickupCodeDisplayFormatter.shortTail(for: coded) == "0317")
        #expect(PickupCodeDisplayFormatter.shortTail(for: trackingOnly) == nil)
    }

    @Test("Parcel detail routing separates Yixiaoji, non-Yixiaoji lockers, stations, and outbound returns")
    func parcelRoutingSingleSourceOfTruth() {
        let syncedLocker = Parcel(pickupCode: "84920317", channel: .locker, stationLabel: "云杉园 3号柜", source: .synced)
        let hiveBox = Parcel(pickupCode: "61047782", channel: .locker, stationLabel: "梧桐街丰巢柜", source: .pasted)
        let plainLocker = Parcel(pickupCode: "84920317", channel: .locker, stationLabel: "东门快递柜", source: .pasted)
        let outboundLocker = Parcel(direction: .outbound, pickupCode: "TH-9048", channel: .locker, source: .pasted)
        let station = Parcel(pickupCode: "3-2-1048", channel: .station, stationLabel: "星河路菜鸟驿站")

        #expect(syncedLocker.detailRoute(isSignedInToYixiaoji: false) == .yixiaojiSmartLocker)
        #expect(hiveBox.detailRoute(isSignedInToYixiaoji: true) == .genericPickupCode)
        #expect(plainLocker.detailRoute(isSignedInToYixiaoji: false) == .genericPickupCode)
        #expect(plainLocker.detailRoute(isSignedInToYixiaoji: true) == .yixiaojiSmartLocker)
        #expect(outboundLocker.detailRoute(isSignedInToYixiaoji: true) == .genericDropoffCode)
        #expect(station.detailRoute(isSignedInToYixiaoji: true) == .genericPickupCode)
    }

    // MARK: - Natural Station Grouping & Outbound Grouping

    @Test("DashboardGroups groups named stations naturally, keeps lockers unified, and counts all pending")
    func naturalStationAndOutboundGrouping() {
        let t1 = Date(timeIntervalSince1970: 1_710_000_000)
        let t2 = Date(timeIntervalSince1970: 1_710_001_000)
        let t3 = Date(timeIntervalSince1970: 1_710_002_000)

        let parcels = [
            Parcel(pickupCode: "3-2-1048", channel: .station, stationLabel: "星河路菜鸟驿站", createdAt: t3),
            Parcel(pickupCode: "1-6-0529", channel: .station, stationLabel: "星河路菜鸟驿站", createdAt: t1),
            Parcel(pickupCode: "8-1-0099", channel: .station, stationLabel: "", createdAt: t2),
            Parcel(pickupCode: "84920317", channel: .locker, stationLabel: "云杉园 3号柜", createdAt: t2),
            Parcel(pickupCode: "61047782", channel: .locker, stationLabel: "梧桐街丰巢柜", createdAt: t1),
            Parcel(direction: .outbound, pickupCode: "TH-9048", channel: .station, stationLabel: "枫林路兔喜退货点", createdAt: t2),
            Parcel(trackingNumber: "YT202600008812", channel: .other, createdAt: t1),
        ]

        let groups = DashboardGroups(parcels: parcels)
        #expect(groups.stationGroups.count == 1)
        #expect(groups.stationGroups[0].stationLabel == "星河路菜鸟驿站")
        #expect(groups.stationGroups[0].parcels.map(\.pickupCode) == ["3-2-1048", "1-6-0529"])
        #expect(groups.channelSections.map(\.channel) == [.station, .locker])
        #expect(groups.channelSections[0].parcels.map(\.pickupCode) == ["8-1-0099"])
        #expect(groups.channelSections[1].parcels.count == 2)
        #expect(groups.outbound.map(\.pickupCode) == ["TH-9048"])
        #expect(groups.awaitingCode.map(\.trackingNumber) == ["YT202600008812"])
        #expect(groups.pendingCount == 7)
    }

    // MARK: - S3 & V6.0 PickupParser Tests

    @Test("PickupParser extracts outbound return codes and return station names while rejecting bank & coupon noise")
    func parserOutboundAndZeroFalsePositives() {
        let parser = PickupParser()

        // Return drop-off code + station name containing "退货点" (S3 #1)
        let returnSMS = "【兔喜生活】请前往枫林路兔喜退货点寄出，退货码 TH-9048。"
        let returnDrafts = parser.parse(returnSMS)
        #expect(returnDrafts.count == 1)
        #expect(returnDrafts[0].direction == .outbound)
        #expect(returnDrafts[0].pickupCode == "TH-9048")
        #expect(returnDrafts[0].channel == .station)
        #expect(returnDrafts[0].stationLabel == "枫林路兔喜退货点")

        // Quoted ping pattern & mail SMS
        let mailSMS = "【中国邮政】您的邮件已到北门驿站，凭「4-1-2088」取件。"
        let mailDrafts = parser.parse(mailSMS)
        #expect(mailDrafts.count == 1)
        #expect(mailDrafts[0].direction == .pickup)
        #expect(mailDrafts[0].pickupCode == "4-1-2088")
        #expect(mailDrafts[0].stationLabel == "北门驿站")

        // Screen 6 Sample 1 (pickup)
        let sample1 = "【菜鸟驿站】您的包裹已到星河路菜鸟驿站，凭取件码 3-2-1048 领取。"
        let sample1Drafts = parser.parse(sample1)
        #expect(sample1Drafts.count == 1)
        #expect(sample1Drafts[0].pickupCode == "3-2-1048")
        #expect(sample1Drafts[0].stationLabel == "星河路菜鸟驿站")

        // Screen 6 Sample 2 (bank withdrawal - must be zero false positives)
        let bankSMS = "【示例银行】您尾号 0000 账户支取 100.00 元，余额 1,000.00 元。"
        #expect(parser.parse(bankSMS).isEmpty)

        // Chinese coupon/promo traps (S3 #2)
        #expect(parser.parse("优惠券领取码 1234").isEmpty)
        #expect(parser.parse("活动期间凭 8888 领取优惠券").isEmpty)
        #expect(parser.parse("活动领取优惠券 8888").isEmpty)
    }
}
