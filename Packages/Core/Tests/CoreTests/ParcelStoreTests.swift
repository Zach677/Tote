import Core
import Foundation
import Testing

@Suite("ParcelStore")
struct ParcelStoreTests {
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("tote-core-tests-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("Returns empty array when store file does not exist")
    func loadMissingFileReturnsEmpty() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ParcelStore(directoryURL: dir)
        let loaded = try store.load()

        #expect(loaded.isEmpty)
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path) == false)
    }

    @Test("Creates parent directories and persists add, update, markPickedUp, restore, and delete")
    func fullCrudRoundTrip() throws {
        let root = makeTempDirectory()
        let nestedDir = root.appendingPathComponent("Nested/Data", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_001_000)
        let t2 = Date(timeIntervalSince1970: 1_700_002_000)
        let t3 = Date(timeIntervalSince1970: 1_700_003_000)

        let store0 = ParcelStore(directoryURL: nestedDir, now: { t0 })
        let draft = ParsedParcelDraft(
            pickupCode: "12-3-0000",
            trackingNumber: "YT0000000000000",
            channel: .station,
            stationLabel: "Demo Station B",
            note: "Demo Item"
        )

        let addResult = try store0.add([draft], source: .pasted)
        let added = try #require(addResult.added.first)
        #expect(addResult.added.count == 1)
        #expect(addResult.updated.isEmpty)
        #expect(addResult.skippedDuplicateCount == 0)
        #expect(addResult.firstAffectedID == added.id)
        #expect(FileManager.default.fileExists(atPath: store0.fileURL.path))

        // Duplicate add is skipped
        let dupResult = try store0.add([draft], source: .pasted)
        #expect(dupResult.added.isEmpty)
        #expect(dupResult.updated.isEmpty)
        #expect(dupResult.skippedDuplicateCount == 1)
        #expect(dupResult.firstAffectedID == nil)

        // Update
        let store1 = ParcelStore(directoryURL: nestedDir, now: { t1 })
        var edited = added
        edited.stationLabel = "North Pickup Point"
        edited.note = "Updated Item"
        let afterUpdate = try store1.update(edited)
        #expect(afterUpdate.count == 1)
        #expect(afterUpdate[0].stationLabel == "North Pickup Point")
        #expect(afterUpdate[0].note == "Updated Item")
        #expect(afterUpdate[0].updatedAt == t1)

        // Mark picked up
        let store2 = ParcelStore(directoryURL: nestedDir, now: { t2 })
        let afterPicked = try store2.markPickedUp(id: added.id)
        #expect(afterPicked[0].status == .pickedUp(at: t2))
        #expect(afterPicked[0].updatedAt == t2)

        // Restore to pending
        let store3 = ParcelStore(directoryURL: nestedDir, now: { t3 })
        let afterRestore = try store3.restoreToPending(id: added.id)
        #expect(afterRestore[0].status == .pending)
        #expect(afterRestore[0].updatedAt == t3)

        // Delete
        let afterDelete = try store3.delete(id: added.id)
        #expect(afterDelete.isEmpty)
        #expect(try store3.load().isEmpty)
    }

    @Test("Upgrades tracking-only parcel on add and reports updated result")
    func addUpgradesTrackingOnlyParcel() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_005_000)

        let store0 = ParcelStore(directoryURL: dir, now: { t0 })
        let trackingDraft = ParsedParcelDraft(
            trackingNumber: "SF0000000000000",
            channel: .sfExpress,
            note: "Demo Item"
        )
        let initial = try store0.add([trackingDraft], source: .pasted)
        let original = try #require(initial.added.first)

        let store1 = ParcelStore(directoryURL: dir, now: { t1 })
        let arrivalDraft = ParsedParcelDraft(
            pickupCode: "12-3-0000",
            trackingNumber: "SF0000000000000",
            channel: .station,
            stationLabel: "Demo Station B"
        )
        let upgraded = try store1.add([arrivalDraft], source: .pasted)

        #expect(upgraded.added.isEmpty)
        #expect(upgraded.updated.count == 1)
        #expect(upgraded.firstAffectedID == original.id)
        #expect(upgraded.updated[0].id == original.id)
        #expect(upgraded.updated[0].pickupCode == "12-3-0000")
        #expect(upgraded.updated[0].channel == .station)
        #expect(upgraded.updated[0].stationLabel == "Demo Station B")
        #expect(upgraded.updated[0].note == "Demo Item")
    }

    @Test("Auto-prunes picked-up parcels older than 30 days while keeping 29-day and exact 30-day entries")
    func retentionBoundaryPruning() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let day: TimeInterval = 86400
        let nowDate = Date(timeIntervalSince1970: 1_710_000_000)
        let kept29Days = nowDate.addingTimeInterval(-29 * day)
        let keptExact30Days = nowDate.addingTimeInterval(-30 * day)
        let pruned30DaysAndOneSecond = nowDate.addingTimeInterval(-(30 * day + 1))
        let pruned31Days = nowDate.addingTimeInterval(-31 * day)
        let oldPendingDate = nowDate.addingTimeInterval(-60 * day)

        // Seed parcels at their historical timestamps
        let seedStore = ParcelStore(directoryURL: dir, now: { oldPendingDate })
        let added = try seedStore.add(
            [
                ParsedParcelDraft(pickupCode: "1-0-0001", channel: .station),
                ParsedParcelDraft(pickupCode: "1-0-0002", channel: .station),
                ParsedParcelDraft(pickupCode: "1-0-0003", channel: .station),
                ParsedParcelDraft(pickupCode: "1-0-0004", channel: .station),
                ParsedParcelDraft(pickupCode: "1-0-0005", channel: .station),
            ],
            source: .manual
        ).added
        try #require(added.count == 5)

        try ParcelStore(directoryURL: dir, now: { kept29Days }).markPickedUp(id: added[0].id)
        try ParcelStore(directoryURL: dir, now: { keptExact30Days }).markPickedUp(id: added[1].id)
        try ParcelStore(directoryURL: dir, now: { pruned30DaysAndOneSecond }).markPickedUp(id: added[2].id)
        try ParcelStore(directoryURL: dir, now: { pruned31Days }).markPickedUp(id: added[3].id)
        // added[4] stays pending even though it is 60 days old

        let checkStore = ParcelStore(directoryURL: dir, retentionDays: 30, now: { nowDate })
        let remaining = try checkStore.load()
        let remainingIDs = Set(remaining.map(\.id))

        #expect(remainingIDs == Set([added[0].id, added[1].id, added[4].id]))
        #expect(remainingIDs.contains(added[2].id) == false)
        #expect(remainingIDs.contains(added[3].id) == false)

        // Confirm pruning was persisted back to disk
        let reloaded = try ParcelStore(directoryURL: dir, retentionDays: 365, now: { nowDate }).load()
        #expect(Set(reloaded.map(\.id)) == remainingIDs)
    }

    @Test("Throws corruptedData on invalid JSON without overwriting the file")
    func corruptedFileIsPreserved() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = ParcelStore(directoryURL: dir)
        let rawCorrupted = Data("{ not valid json".utf8)
        try rawCorrupted.write(to: store.fileURL)

        do {
            _ = try store.load()
            Issue.record("Expected ParcelStoreError.corruptedData")
        } catch ParcelStoreError.corruptedData {
            // Expected error
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        let untouched = try Data(contentsOf: store.fileURL)
        #expect(untouched == rawCorrupted)
    }

    @Test("Validates invalid parcels and missing parcel IDs")
    func errorHandlingForInvalidOperations() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ParcelStore(directoryURL: dir)
        let missingID = UUID()

        #expect(throws: ParcelStoreError.invalidParcel) {
            try store.add([ParsedParcelDraft()], source: .manual)
        }
        #expect(throws: ParcelStoreError.invalidParcel) {
            try store.update(Parcel())
        }
        #expect(throws: ParcelStoreError.parcelNotFound(missingID)) {
            try store.update(Parcel(id: missingID, pickupCode: "12-3-0000"))
        }
        #expect(throws: ParcelStoreError.parcelNotFound(missingID)) {
            try store.markPickedUp(id: missingID)
        }
        #expect(throws: ParcelStoreError.parcelNotFound(missingID)) {
            try store.restoreToPending(id: missingID)
        }
        #expect(throws: ParcelStoreError.parcelNotFound(missingID)) {
            try store.delete(id: missingID)
        }
    }

    @Test("Rejects unsupported schema version without clobbering file and decodes whole-second ISO-8601 dates")
    func schemaVersionAndWholeSecondISO8601() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let store = ParcelStore(
            directoryURL: dir,
            now: { Date(timeIntervalSince1970: 1_764_144_000) }
        )

        let futureSchemaJSON = Data(#"{"schemaVersion":99,"parcels":[]}"#.utf8)
        try futureSchemaJSON.write(to: store.fileURL)

        do {
            _ = try store.load()
            Issue.record("Expected corruptedData for unsupported schema version")
        } catch ParcelStoreError.corruptedData {
            // Expected
        }
        #expect(try Data(contentsOf: store.fileURL) == futureSchemaJSON)

        let wholeSecondJSON = Data(
            """
            {
              "schemaVersion": 1,
              "parcels": [
                {
                  "id": "00000000-0000-0000-0000-000000000010",
                  "pickupCode": "12-3-0000",
                  "trackingNumber": "YT0000000000000",
                  "channel": "station",
                  "stationLabel": "Demo Station B",
                  "note": "",
                  "lockerMAC": "",
                  "lockerSiteID": "",
                  "status": { "pending": {} },
                  "source": "pasted",
                  "createdAt": "2025-11-26T08:00:00Z",
                  "updatedAt": "2025-11-26T08:00:00Z"
                }
              ]
            }
            """.utf8
        )
        try wholeSecondJSON.write(to: store.fileURL)

        let loaded = try store.load()
        let parcel = try #require(loaded.first)
        #expect(loaded.count == 1)
        #expect(parcel.pickupCode == "12-3-0000")
        #expect(parcel.channel == .station)
    }

    @Test("Throws corruptedData on unknown channel string without overwriting the file")
    func rejectsUnknownChannelJSONAsCorruptedData() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let store = ParcelStore(directoryURL: dir)
        let unknownChannelJSON = Data(
            """
            {
              "schemaVersion": 1,
              "parcels": [
                {
                  "id": "00000000-0000-0000-0000-000000000088",
                  "pickupCode": "12-3-0000",
                  "trackingNumber": "",
                  "channel": "unknownBrand",
                  "stationLabel": "",
                  "note": "",
                  "lockerMAC": "",
                  "lockerSiteID": "",
                  "status": { "pending": {} },
                  "source": "manual",
                  "createdAt": "2025-11-26T08:00:00Z",
                  "updatedAt": "2025-11-26T08:00:00Z"
                }
              ]
            }
            """.utf8
        )
        try unknownChannelJSON.write(to: store.fileURL)

        do {
            _ = try store.load()
            Issue.record("Expected ParcelStoreError.corruptedData for unknown channel string")
        } catch ParcelStoreError.corruptedData {
            // Expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(try Data(contentsOf: store.fileURL) == unknownChannelJSON)
    }

    @Test("Coalesces intra-batch tracking-only and arrival drafts into a single added parcel")
    func intraBatchTrackingUpgradeReportsSingleAddedParcel() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let nowDate = Date(timeIntervalSince1970: 1_700_000_000)
        let store = ParcelStore(directoryURL: dir, now: { nowDate })

        let trackingDraft = ParsedParcelDraft(trackingNumber: "YT0000000000000", channel: .other)
        let arrivalDraft = ParsedParcelDraft(
            pickupCode: "12-3-0000",
            trackingNumber: "YT0000000000000",
            channel: .station,
            stationLabel: "Demo Station B"
        )

        let result = try store.add([trackingDraft, arrivalDraft], source: .pasted)
        #expect(result.added.count == 1)
        #expect(result.updated.isEmpty)
        #expect(result.skippedDuplicateCount == 0)
        #expect(result.added[0].pickupCode == "12-3-0000")
        #expect(result.added[0].trackingNumber == "YT0000000000000")
        #expect(result.added[0].channel == .station)
        #expect(try store.load().count == 1)
    }

    @Test("Rejects duplicate parcel IDs on disk as corruptedData without overwriting file")
    func duplicateIDsOnDiskThrowCorruptedData() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let store = ParcelStore(directoryURL: dir)
        let dupJSON = Data(
            """
            {
              "schemaVersion": 1,
              "parcels": [
                {
                  "id": "00000000-0000-0000-0000-000000000099",
                  "pickupCode": "1-0-0001",
                  "trackingNumber": "",
                  "channel": "station",
                  "stationLabel": "",
                  "note": "",
                  "lockerMAC": "",
                  "lockerSiteID": "",
                  "status": { "pending": {} },
                  "source": "manual",
                  "createdAt": "2025-11-26T08:00:00Z",
                  "updatedAt": "2025-11-26T08:00:00Z"
                },
                {
                  "id": "00000000-0000-0000-0000-000000000099",
                  "pickupCode": "1-0-0002",
                  "trackingNumber": "",
                  "channel": "locker",
                  "stationLabel": "",
                  "note": "",
                  "lockerMAC": "",
                  "lockerSiteID": "",
                  "status": { "pending": {} },
                  "source": "manual",
                  "createdAt": "2025-11-26T08:00:00Z",
                  "updatedAt": "2025-11-26T08:00:00Z"
                }
              ]
            }
            """.utf8
        )
        try dupJSON.write(to: store.fileURL)

        do {
            _ = try store.load()
            Issue.record("Expected ParcelStoreError.corruptedData for duplicate IDs")
        } catch ParcelStoreError.corruptedData {
            // Expected
        }
        #expect(try Data(contentsOf: store.fileURL) == dupJSON)
    }

    @Test("Keeps exact 30-day boundary picked-up parcel when now has sub-millisecond fractional seconds")
    func subMillisecondRetentionBoundary() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let subMsNow = Date(timeIntervalSince1970: 1_710_000_000.0004)
        let exact30DaysAgo = subMsNow.addingTimeInterval(-30 * 86400)
        let seedStore = ParcelStore(directoryURL: dir, now: { exact30DaysAgo })

        let added = try seedStore.add(
            [ParsedParcelDraft(pickupCode: "1-0-0001", channel: .station)],
            source: .manual
        ).added
        try seedStore.markPickedUp(id: added[0].id)

        let checkStore = ParcelStore(directoryURL: dir, retentionDays: 30, now: { subMsNow })
        let reloaded = try checkStore.load()
        #expect(reloaded.count == 1)
    }

    @Test("reconcileStationLabel conditionally heals only stationLabel and protects concurrent edits")
    func reconcileStationLabelGuardsTargetNoteStatusAndDeletion() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_000_100)
        let t2 = Date(timeIntervalSince1970: 1_700_000_200)
        let store0 = ParcelStore(directoryURL: dir, now: { t0 })

        let added = try store0.add(
            [
                ParsedParcelDraft(
                    pickupCode: "05240010",
                    trackingNumber: "YT0000000000010",
                    channel: .locker,
                    stationLabel: "STO",
                    note: "Original Note",
                    lockerMAC: "AA:BB:CC:DD:EE:10",
                    lockerSiteID: "42"
                ),
            ],
            source: .synced
        ).added
        var parcel = try #require(added.first)

        // Concurrent note edit before late cabinet resolution arrives must be preserved.
        parcel.note = "Updated Note"
        try store0.update(parcel)

        let store1 = ParcelStore(directoryURL: dir, now: { t1 })
        let healed = try store1.reconcileStationLabel(
            id: parcel.id,
            expectedStationLabel: "STO",
            expectedLockerMAC: "aa:bb:cc:dd:ee:10",
            expectedLockerSiteID: "42",
            resolvedLabel: "Sample Locker A1"
        )
        let updated = try #require(healed)
        #expect(updated.stationLabel == "Sample Locker A1")
        #expect(updated.lockerMAC == "AA:BB:CC:DD:EE:10")
        #expect(updated.lockerSiteID == "42")
        #expect(updated.note == "Updated Note")
        #expect(updated.updatedAt == t1)

        // Manual label edit: stale expectedStationLabel must NOT overwrite it.
        var manuallyRenamed = updated
        manuallyRenamed.stationLabel = "My Custom Locker"
        try store1.update(manuallyRenamed)
        #expect(
            try store1.reconcileStationLabel(
                id: parcel.id,
                expectedStationLabel: "Sample Locker A1",
                expectedLockerMAC: "AA:BB:CC:DD:EE:10",
                expectedLockerSiteID: "42",
                resolvedLabel: "Other Locker"
            ) == nil
        )
        #expect(try store1.load().first?.stationLabel == "My Custom Locker")

        // Manual cabinet switch: stale expected MAC/siteID must NOT overwrite new target's label.
        var switched = manuallyRenamed
        switched.lockerMAC = "AA:BB:CC:DD:EE:20"
        switched.lockerSiteID = "43"
        switched.stationLabel = "Sample Locker B2"
        try store1.update(switched)
        #expect(
            try store1.reconcileStationLabel(
                id: parcel.id,
                expectedStationLabel: "Sample Locker B2",
                expectedLockerMAC: "AA:BB:CC:DD:EE:10",
                expectedLockerSiteID: "42",
                resolvedLabel: "Sample Locker A1"
            ) == nil
        )
        let afterSwitchCheck = try #require(try store1.load().first)
        #expect(afterSwitchCheck.stationLabel == "Sample Locker B2")
        #expect(afterSwitchCheck.lockerMAC == "AA:BB:CC:DD:EE:20")
        #expect(afterSwitchCheck.lockerSiteID == "43")

        // Picked-up parcel: late reconciliation must do nothing.
        let store2 = ParcelStore(directoryURL: dir, now: { t2 })
        try store2.markPickedUp(id: parcel.id)
        #expect(
            try store2.reconcileStationLabel(
                id: parcel.id,
                expectedStationLabel: "Sample Locker B2",
                expectedLockerMAC: "AA:BB:CC:DD:EE:20",
                expectedLockerSiteID: "43",
                resolvedLabel: "Late Label"
            ) == nil
        )
        #expect(try store2.load().first?.stationLabel == "Sample Locker B2")

        // Deleted parcel: late reconciliation must NOT recreate the record.
        try store2.delete(id: parcel.id)
        #expect(
            try store2.reconcileStationLabel(
                id: parcel.id,
                expectedStationLabel: "Sample Locker B2",
                expectedLockerMAC: "AA:BB:CC:DD:EE:20",
                expectedLockerSiteID: "43",
                resolvedLabel: "Ghost Label"
            ) == nil
        )
        #expect(try store2.load().isEmpty)
    }

    @Test("syncSyncedParcels heals STO label for same target without mutating conflicting targets or wiping valid labels")
    func syncSyncedParcelsProtectsConflictingTargetsAndValidLabels() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ParcelStore(directoryURL: dir)
        let added = try store.add(
            [
                ParsedParcelDraft(
                    pickupCode: "05240020",
                    channel: .locker,
                    stationLabel: "STO",
                    note: "Keep Me",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
            ],
            source: .synced
        ).added
        let original = try #require(added.first)

        // Same pickup code but conflicting locker target -> must NOT overwrite target or paste new label.
        let conflictResult = try store.syncSyncedParcels([
            ParsedParcelDraft(
                pickupCode: "05240020",
                channel: .locker,
                stationLabel: "Sample Locker B2",
                lockerMAC: "MAC-B2",
                lockerSiteID: "43"
            ),
        ])
        #expect(conflictResult.updated.isEmpty)
        let afterConflict = try #require(try store.load().first)
        #expect(afterConflict.id == original.id)
        #expect(afterConflict.stationLabel == "STO")
        #expect(afterConflict.lockerMAC == "MAC-A1")
        #expect(afterConflict.lockerSiteID == "42")
        #expect(afterConflict.note == "Keep Me")

        // Same target with resolved real cabinet name -> heals stationLabel, keeps target & note intact.
        let healResult = try store.syncSyncedParcels([
            ParsedParcelDraft(
                pickupCode: "05240020",
                channel: .locker,
                stationLabel: "Sample Locker A1",
                lockerMAC: "MAC-A1",
                lockerSiteID: "42"
            ),
        ])
        #expect(healResult.updated.count == 1)
        let afterHeal = try #require(try store.load().first)
        #expect(afterHeal.stationLabel == "Sample Locker A1")
        #expect(afterHeal.lockerMAC == "MAC-A1")
        #expect(afterHeal.lockerSiteID == "42")
        #expect(afterHeal.note == "Keep Me")

        // Subsequent sync with empty cabinetName (e.g. cabinet list temporarily failed) preserves valid label.
        let emptyLabelSync = try store.syncSyncedParcels([
            ParsedParcelDraft(
                pickupCode: "05240020",
                channel: .locker,
                stationLabel: "",
                lockerMAC: "MAC-A1",
                lockerSiteID: "42"
            ),
        ])
        #expect(emptyLabelSync.updated.isEmpty)
        #expect(try store.load().first?.stationLabel == "Sample Locker A1")

        // Disjoint locker identifiers (existing MAC only vs incoming siteID only) never prove same cabinet.
        let disjointAdded = try store.add(
            [
                ParsedParcelDraft(
                    pickupCode: "05240021",
                    channel: .locker,
                    stationLabel: "STO",
                    lockerMAC: "MAC-ONLY",
                    lockerSiteID: ""
                ),
            ],
            source: .synced
        ).added
        let disjointOriginal = try #require(disjointAdded.first)
        let disjointSync = try store.syncSyncedParcels([
            ParsedParcelDraft(
                pickupCode: "05240021",
                channel: .locker,
                stationLabel: "Unrelated Locker",
                lockerMAC: "",
                lockerSiteID: "99"
            ),
        ])
        #expect(disjointSync.added.isEmpty)
        #expect(disjointSync.updated.isEmpty)
        let afterDisjoint = try #require(try store.load().first(where: { $0.id == disjointOriginal.id }))
        #expect(afterDisjoint.stationLabel == "STO")
        #expect(afterDisjoint.lockerMAC == "MAC-ONLY")
        #expect(afterDisjoint.lockerSiteID.isEmpty)
    }

    @Test("syncSyncedParcels keeps returned parcel pending when two cabinets share a pickup code and remote omits tracking")
    func sameCodeDifferentCabinetsKeepsReturnedParcelPending() throws {
        func makeDraft(
            mac: String,
            tracking: String,
            label: String = "STO"
        ) -> ParsedParcelDraft {
            ParsedParcelDraft(
                pickupCode: "123456",
                trackingNumber: tracking,
                channel: .locker,
                stationLabel: label,
                lockerMAC: mac
            )
        }

        // Case 1: With baseline snapshot (pull-to-refresh / manual sync path)
        do {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let store = ParcelStore(directoryURL: dir)
            _ = try store.syncSyncedParcels([
                makeDraft(mac: "SYN-A", tracking: "TRACK-A"),
                makeDraft(mac: "SYN-B", tracking: "TRACK-B"),
            ])
            let baseline = try store.load()
            #expect(baseline.map(\.lockerMAC) == ["SYN-A", "SYN-B"])

            let result = try store.syncSyncedParcels(
                [makeDraft(mac: "SYN-B", tracking: "", label: "Sample Locker B2")],
                markMissingSyncedLockerParcelsPickedUp: true,
                baselineParcels: baseline
            )

            let rows = try store.load()
            let pending = rows.filter(\.isPending)
            #expect(pending.map(\.lockerMAC) == ["SYN-B"])
            #expect(pending.first?.trackingNumber == "TRACK-B")
            #expect(pending.first?.stationLabel == "Sample Locker B2")

            let parcelA = try #require(rows.first(where: { $0.lockerMAC == "SYN-A" }))
            #expect(parcelA.isPickedUp)
            #expect(parcelA.stationLabel == "STO")
            #expect(result.markedPickedUpCount == 1)
            #expect(result.added.isEmpty)
        }

        // Case 2: Without baseline snapshot (compatible-candidate fallback path)
        do {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let store = ParcelStore(directoryURL: dir)
            _ = try store.syncSyncedParcels([
                makeDraft(mac: "SYN-A", tracking: "TRACK-A"),
                makeDraft(mac: "SYN-B", tracking: "TRACK-B"),
            ])

            let result = try store.syncSyncedParcels(
                [makeDraft(mac: "SYN-B", tracking: "")],
                markMissingSyncedLockerParcelsPickedUp: true
            )

            let rows = try store.load()
            #expect(rows.filter(\.isPending).map(\.lockerMAC) == ["SYN-B"])
            #expect(rows.first(where: { $0.lockerMAC == "SYN-A" })?.isPickedUp == true)
            #expect(result.markedPickedUpCount == 1)
            #expect(result.added.isEmpty)
        }
    }

    @Test("syncSyncedParcels fails closed on genuinely ambiguous same-code candidates without overwriting or marking picked up")
    func syncSyncedParcelsFailsClosedOnAmbiguousCandidates() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = ParcelStore(directoryURL: dir)
        _ = try store.syncSyncedParcels([
            ParsedParcelDraft(
                pickupCode: "654321",
                trackingNumber: "TRACK-1",
                channel: .locker,
                stationLabel: "STO",
                lockerMAC: "SYN-SAME"
            ),
            ParsedParcelDraft(
                pickupCode: "654321",
                trackingNumber: "TRACK-2",
                channel: .locker,
                stationLabel: "STO",
                lockerMAC: "SYN-SAME"
            ),
        ])
        let baseline = try store.load()
        #expect(baseline.count == 2)

        // Incoming draft omits tracking number while two pending parcels share both code and cabinet MAC.
        let result = try store.syncSyncedParcels(
            [
                ParsedParcelDraft(
                    pickupCode: "654321",
                    trackingNumber: "",
                    channel: .locker,
                    stationLabel: "Sample Locker Ambiguous",
                    lockerMAC: "SYN-SAME"
                ),
            ],
            markMissingSyncedLockerParcelsPickedUp: true,
            baselineParcels: baseline
        )

        #expect(result.added.isEmpty)
        #expect(result.updated.isEmpty)
        #expect(result.markedPickedUpCount == 0)

        let rows = try store.load()
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.isPending })
        #expect(rows.allSatisfy { $0.stationLabel == "STO" })
    }

    @Test("hasConflictingLockerTarget enforces shared identifier and rejects disjoint siteID vs MAC")
    func sharedLockerTargetIdentityPredicate() {
        #expect(!ParcelStore.hasConflictingLockerTarget(existingMAC: "", existingSiteID: "", incomingMAC: "MAC-A1", incomingSiteID: ""))
        #expect(!ParcelStore.hasConflictingLockerTarget(existingMAC: "", existingSiteID: "42", incomingMAC: "MAC-A1", incomingSiteID: "42"))
        #expect(!ParcelStore.hasConflictingLockerTarget(existingMAC: "MAC-A1", existingSiteID: "", incomingMAC: "mac-a1", incomingSiteID: "42"))
        #expect(ParcelStore.hasConflictingLockerTarget(existingMAC: "", existingSiteID: "42", incomingMAC: "MAC-UNVERIFIED", incomingSiteID: ""))
        #expect(ParcelStore.hasConflictingLockerTarget(existingMAC: "MAC-A1", existingSiteID: "", incomingMAC: "", incomingSiteID: "42"))
        #expect(ParcelStore.hasConflictingLockerTarget(existingMAC: "", existingSiteID: "42", incomingMAC: "", incomingSiteID: ""))
        #expect(ParcelStore.hasConflictingLockerTarget(existingMAC: "MAC-A1", existingSiteID: "42", incomingMAC: "MAC-B2", incomingSiteID: "42"))
        #expect(ParcelStore.hasConflictingLockerTarget(existingMAC: "MAC-A1", existingSiteID: "42", incomingMAC: "MAC-A1", incomingSiteID: "43"))
    }

    @Test("syncSyncedParcels with baseline skips mid-flight edits, pickups, and deletions while adding genuinely new parcels")
    func syncSyncedParcelsWithBaselineProtectsConcurrentMutations() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000.345)
        let store = ParcelStore(directoryURL: dir, now: { fixedNow })

        let seeded = try store.add(
            [
                ParsedParcelDraft(
                    pickupCode: "05240101",
                    channel: .locker,
                    stationLabel: "STO",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
                ParsedParcelDraft(
                    pickupCode: "05240102",
                    channel: .locker,
                    stationLabel: "STO",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
                ParsedParcelDraft(
                    pickupCode: "05240103",
                    channel: .locker,
                    stationLabel: "STO",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
                ParsedParcelDraft(
                    pickupCode: "05240104",
                    channel: .locker,
                    stationLabel: "STO",
                    lockerMAC: "MAC-A1",
                    lockerSiteID: "42"
                ),
            ],
            source: .synced
        ).added
        let editedParcel = seeded[0]
        let pickedUpParcel = seeded[1]
        let deletedParcel = seeded[2]
        let untouchedParcel = seeded[3]

        let baseline = try store.load()

        // Concurrent local mutations while remote sync is in flight (even with same clock timestamp):
        var renamed = editedParcel
        renamed.stationLabel = "My Custom Locker"
        try store.update(renamed)
        try store.markPickedUp(id: pickedUpParcel.id)
        try store.delete(id: deletedParcel.id)

        let result = try store.syncSyncedParcels(
            [
                ParsedParcelDraft(pickupCode: "05240101", channel: .locker, stationLabel: "Sample Locker A1", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240102", channel: .locker, stationLabel: "Sample Locker A1", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240103", channel: .locker, stationLabel: "Sample Locker A1", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240104", channel: .locker, stationLabel: "Sample Locker A1", lockerMAC: "MAC-A1", lockerSiteID: "42"),
                ParsedParcelDraft(pickupCode: "05240199", channel: .locker, stationLabel: "Sample Locker A1", lockerMAC: "MAC-A1", lockerSiteID: "42"),
            ],
            markMissingSyncedLockerParcelsPickedUp: true,
            baselineParcels: baseline
        )

        #expect(result.added.map(\.pickupCode) == ["05240199"])
        #expect(result.updated.map(\.id) == [untouchedParcel.id])
        #expect(result.markedPickedUpCount == 0)

        let reloaded = try store.load()
        #expect(reloaded.count == 4)

        let persistedEdited = try #require(reloaded.first(where: { $0.id == editedParcel.id }))
        #expect(persistedEdited.isPending)
        #expect(persistedEdited.stationLabel == "My Custom Locker")

        let persistedPickedUp = reloaded.filter { $0.pickupCode == "05240102" }
        #expect(persistedPickedUp.count == 1)
        #expect(!persistedPickedUp[0].isPending)

        #expect(!reloaded.contains(where: { $0.pickupCode == "05240103" }))

        let persistedUntouched = try #require(reloaded.first(where: { $0.id == untouchedParcel.id }))
        #expect(persistedUntouched.isPending)
        #expect(persistedUntouched.stationLabel == "Sample Locker A1")

        let persistedNew = try #require(reloaded.first(where: { $0.pickupCode == "05240199" }))
        #expect(persistedNew.isPending)
        #expect(persistedNew.stationLabel == "Sample Locker A1")
    }

    @Test("syncSyncedParcels keeps both distinct remote parcels and untouched pasted row in A/B and B/A orders")
    func twoDistinctRemoteParcelsDoNotClaimUntargetedBaseline() throws {
        func makeDraft(mac: String, tracking: String, note: String = "") -> ParsedParcelDraft {
            ParsedParcelDraft(
                pickupCode: "123456",
                trackingNumber: tracking,
                channel: .locker,
                note: note,
                lockerMAC: mac
            )
        }

        let draftA = makeDraft(mac: "SYN-A", tracking: "TRACK-A")
        let draftB = makeDraft(mac: "SYN-B", tracking: "TRACK-B")

        for useBaseline in [true, false] {
            for orderedBatch in [[draftA, draftB], [draftB, draftA]] {
                let dir = makeTempDirectory()
                defer { try? FileManager.default.removeItem(at: dir) }

                let store = ParcelStore(directoryURL: dir)
                let pasted = try #require(
                    try store.add([makeDraft(mac: "", tracking: "", note: "Pasted Note")], source: .pasted).added.first
                )
                let base = try store.load()

                let result = try store.syncSyncedParcels(
                    orderedBatch,
                    markMissingSyncedLockerParcelsPickedUp: true,
                    baselineParcels: useBaseline ? base : nil
                )
                #expect(result.added.count == 2)
                #expect(result.updated.isEmpty)
                #expect(result.markedPickedUpCount == 0)

                let rows = try store.load()
                let pending = rows.filter(\.isPending)
                #expect(pending.count == 3)

                let targeted = pending.filter { !$0.lockerMAC.isEmpty }
                #expect(targeted.map(\.lockerMAC).sorted() == ["SYN-A", "SYN-B"])
                #expect(targeted.first(where: { $0.lockerMAC == "SYN-A" })?.trackingNumber == "TRACK-A")
                #expect(targeted.first(where: { $0.lockerMAC == "SYN-B" })?.trackingNumber == "TRACK-B")
                #expect(targeted.allSatisfy { $0.source == .synced })

                let preserved = try #require(pending.first(where: { $0.id == pasted.id }))
                #expect(preserved.note == "Pasted Note")
                #expect(preserved.lockerMAC.isEmpty)
                #expect(preserved.lockerSiteID.isEmpty)
                #expect(preserved.trackingNumber.isEmpty)
                #expect(preserved.source == .pasted)

                // Subsequent syncs (including reversed order and repeated remote entries) deduplicate cleanly.
                for repeatBatch in [[draftA, draftB], [draftB, draftA], [draftA, draftA, draftB]] {
                    let repeatBase = try store.load()
                    let repeatResult = try store.syncSyncedParcels(
                        repeatBatch,
                        markMissingSyncedLockerParcelsPickedUp: true,
                        baselineParcels: useBaseline ? repeatBase : nil
                    )
                    #expect(repeatResult.added.isEmpty)
                    #expect(repeatResult.updated.isEmpty)
                    #expect(repeatResult.markedPickedUpCount == 0)

                    let afterRepeat = try store.load().filter(\.isPending)
                    #expect(afterRepeat.count == 3)
                    #expect(afterRepeat.filter { !$0.lockerMAC.isEmpty }.map(\.lockerMAC).sorted() == ["SYN-A", "SYN-B"])
                    let repeatPreserved = try #require(afterRepeat.first(where: { $0.id == pasted.id }))
                    #expect(repeatPreserved.note == "Pasted Note")
                    #expect(repeatPreserved.lockerMAC.isEmpty)
                }
            }
        }
    }

    @Test("syncSyncedParcels avoids merging same-cabinet parcels with distinct tracking numbers and preserves contested local rows")
    func sameCabinetDifferentTrackingNumbersDoNotMergeOrClaimContestedRow() throws {
        let draftA = ParsedParcelDraft(
            pickupCode: "123456",
            trackingNumber: "TRACK-A",
            channel: .locker,
            stationLabel: "Sample Locker A1",
            lockerMAC: "SYN-A"
        )
        let draftB = ParsedParcelDraft(
            pickupCode: "123456",
            trackingNumber: "TRACK-B",
            channel: .locker,
            stationLabel: "Sample Locker A1",
            lockerMAC: "SYN-A"
        )

        // Case 1: Local untargeted pasted row + two remote parcels at same cabinet with different tracking numbers
        for orderedBatch in [[draftA, draftB], [draftB, draftA]] {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let store = ParcelStore(directoryURL: dir)
            let pasted = try #require(
                try store.add(
                    [ParsedParcelDraft(pickupCode: "123456", channel: .locker, note: "Untargeted Note")],
                    source: .pasted
                ).added.first
            )
            let base = try store.load()

            let result = try store.syncSyncedParcels(
                orderedBatch,
                markMissingSyncedLockerParcelsPickedUp: true,
                baselineParcels: base
            )
            #expect(result.added.count == 2)
            #expect(result.updated.isEmpty)
            #expect(result.markedPickedUpCount == 0)

            let pending = try store.load().filter(\.isPending)
            #expect(pending.count == 3)
            #expect(pending.filter { !$0.trackingNumber.isEmpty }.map(\.trackingNumber).sorted() == ["TRACK-A", "TRACK-B"])
            let preserved = try #require(pending.first(where: { $0.id == pasted.id }))
            #expect(preserved.note == "Untargeted Note")
            #expect(preserved.lockerMAC.isEmpty)
            #expect(preserved.trackingNumber.isEmpty)

            // Re-syncing deduplicates both tracked parcels without duplicates.
            let repeatResult = try store.syncSyncedParcels(
                orderedBatch.reversed(),
                markMissingSyncedLockerParcelsPickedUp: true,
                baselineParcels: try store.load()
            )
            #expect(repeatResult.added.isEmpty)
            #expect(repeatResult.updated.isEmpty)
            #expect(try store.load().filter(\.isPending).count == 3)
        }

        // Case 2: Local tracking-less synced row at SYN-A + two remote parcels at SYN-A with different tracking numbers
        for orderedBatch in [[draftA, draftB], [draftB, draftA]] {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let store = ParcelStore(directoryURL: dir)
            let trackless = try #require(
                try store.add(
                    [ParsedParcelDraft(pickupCode: "123456", channel: .locker, note: "Trackless Note", lockerMAC: "SYN-A")],
                    source: .synced
                ).added.first
            )
            let base = try store.load()

            let result = try store.syncSyncedParcels(
                orderedBatch,
                markMissingSyncedLockerParcelsPickedUp: true,
                baselineParcels: base
            )
            #expect(result.added.count == 2)
            #expect(result.updated.isEmpty)
            #expect(result.markedPickedUpCount == 0)

            let pending = try store.load().filter(\.isPending)
            #expect(pending.count == 3)
            #expect(pending.filter { !$0.trackingNumber.isEmpty }.map(\.trackingNumber).sorted() == ["TRACK-A", "TRACK-B"])
            let preserved = try #require(pending.first(where: { $0.id == trackless.id }))
            #expect(preserved.note == "Trackless Note")
            #expect(preserved.lockerMAC == "SYN-A")
            #expect(preserved.trackingNumber.isEmpty)
        }
    }

    @Test("syncSyncedParcels still enriches untargeted row when same remote parcel is repeated in one batch")
    func repeatedIdenticalRemoteDraftStillEnrichesUntargetedParcel() throws {
        let partial = ParsedParcelDraft(
            pickupCode: "123456",
            trackingNumber: "TRACK-A",
            channel: .locker,
            stationLabel: "Sample Locker A1",
            lockerMAC: "SYN-A",
            lockerSiteID: ""
        )
        let full = ParsedParcelDraft(
            pickupCode: "123456",
            trackingNumber: "TRACK-A",
            channel: .locker,
            stationLabel: "Sample Locker A1",
            lockerMAC: "SYN-A",
            lockerSiteID: "42"
        )

        for orderedBatch in [[partial, full], [full, partial]] {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let store = ParcelStore(directoryURL: dir)
            let pasted = try #require(
                try store.add(
                    [ParsedParcelDraft(pickupCode: "123456", channel: .locker, note: "Single Parcel")],
                    source: .pasted
                ).added.first
            )
            let base = try store.load()

            let result = try store.syncSyncedParcels(
                orderedBatch,
                markMissingSyncedLockerParcelsPickedUp: true,
                baselineParcels: base
            )
            #expect(result.added.isEmpty)
            #expect(result.updated.map(\.id) == [pasted.id])
            #expect(result.markedPickedUpCount == 0)

            let pending = try store.load().filter(\.isPending)
            #expect(pending.count == 1)
            let enriched = try #require(pending.first)
            #expect(enriched.id == pasted.id)
            #expect(enriched.note == "Single Parcel")
            #expect(enriched.lockerMAC == "SYN-A")
            #expect(enriched.lockerSiteID == "42")
            #expect(enriched.trackingNumber == "TRACK-A")
            #expect(enriched.source == .synced)
        }
    }

    @Test("syncSyncedParcels preserves mid-flight manual cabinet assignment on previously untargeted row without duplicating")
    func midFlightManualCabinetAssignmentPreservedWhenBatchHasTwoDistinctParcels() throws {
        let draftA = ParsedParcelDraft(
            pickupCode: "123456",
            trackingNumber: "TRACK-A",
            channel: .locker,
            stationLabel: "Sample Locker A1",
            lockerMAC: "SYN-A"
        )
        let draftB = ParsedParcelDraft(
            pickupCode: "123456",
            trackingNumber: "TRACK-B",
            channel: .locker,
            stationLabel: "Sample Locker B2",
            lockerMAC: "SYN-B"
        )

        for orderedBatch in [[draftA, draftB], [draftB, draftA]] {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }

            let store = ParcelStore(directoryURL: dir)
            var pasted = try #require(
                try store.add(
                    [ParsedParcelDraft(pickupCode: "123456", channel: .locker, note: "Original Note")],
                    source: .pasted
                ).added.first
            )
            let base = try store.load()

            // Mid-flight local edit assigns the pasted parcel to SYN-A with a custom note.
            pasted.lockerMAC = "SYN-A"
            pasted.note = "Manual SYN-A"
            try store.update(pasted)

            let result = try store.syncSyncedParcels(
                orderedBatch,
                markMissingSyncedLockerParcelsPickedUp: true,
                baselineParcels: base
            )
            #expect(result.added.map(\.lockerMAC) == ["SYN-B"])
            #expect(result.updated.isEmpty)
            #expect(result.markedPickedUpCount == 0)

            let pending = try store.load().filter(\.isPending)
            #expect(pending.count == 2)
            let manualA = try #require(pending.first(where: { $0.id == pasted.id }))
            #expect(manualA.lockerMAC == "SYN-A")
            #expect(manualA.note == "Manual SYN-A")
            let syncedB = try #require(pending.first(where: { $0.lockerMAC == "SYN-B" }))
            #expect(syncedB.trackingNumber == "TRACK-B")
        }
    }
}
