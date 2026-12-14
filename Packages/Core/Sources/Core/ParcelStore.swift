import Foundation

public enum ParcelStoreError: Error, Equatable, Sendable {
    case corruptedData(String)
    case parcelNotFound(UUID)
    case invalidParcel
    case ioFailure(String)
}

public struct AddParcelsResult: Equatable, Sendable {
    public var added: [Parcel]
    public var updated: [Parcel]
    public var skippedDuplicateCount: Int
    public var markedPickedUpCount: Int
    public var firstAffectedID: UUID?

    public init(
        added: [Parcel] = [],
        updated: [Parcel] = [],
        skippedDuplicateCount: Int = 0,
        markedPickedUpCount: Int = 0,
        firstAffectedID: UUID? = nil
    ) {
        self.added = added
        self.updated = updated
        self.skippedDuplicateCount = skippedDuplicateCount
        self.markedPickedUpCount = markedPickedUpCount
        self.firstAffectedID = firstAffectedID
    }
}

public struct ParcelStore: Sendable {
    public static let defaultFileName = "parcels.json"
    public static let defaultRetentionDays = 30
    public static let currentSchemaVersion = 1

    public let fileURL: URL
    private let retentionDaysProvider: @Sendable () -> Int?
    private let now: @Sendable () -> Date

    public var currentRetentionDays: Int? {
        retentionDaysProvider().map { max(0, $0) }
    }

    public init(
        fileURL: URL,
        retentionDays: Int = ParcelStore.defaultRetentionDays,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        let clampedDays = max(0, retentionDays)
        self.fileURL = fileURL
        retentionDaysProvider = { clampedDays }
        self.now = now
    }

    public init(
        directoryURL: URL,
        fileName: String = ParcelStore.defaultFileName,
        retentionDays: Int = ParcelStore.defaultRetentionDays,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.init(
            fileURL: directoryURL.appendingPathComponent(fileName, isDirectory: false),
            retentionDays: retentionDays,
            now: now
        )
    }

    public init(
        fileURL: URL,
        retentionDaysProvider: @escaping @Sendable () -> Int?,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.fileURL = fileURL
        self.retentionDaysProvider = retentionDaysProvider
        self.now = now
    }

    public init(
        directoryURL: URL,
        fileName: String = ParcelStore.defaultFileName,
        retentionDaysProvider: @escaping @Sendable () -> Int?,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.init(
            fileURL: directoryURL.appendingPathComponent(fileName, isDirectory: false),
            retentionDaysProvider: retentionDaysProvider,
            now: now
        )
    }

    public func load() throws -> [Parcel] {
        let parcels = try readParcelsFromDisk()
        let retained = filterRetained(
            parcels,
            retentionDays: currentRetentionDays,
            relativeTo: now()
        )

        if retained.count != parcels.count {
            try saveParcelsToDisk(retained)
        }

        return retained
    }

    /// Counts how many currently stored picked-up parcels would be immediately pruned
    /// if the store switches to `policy`, without modifying disk.
    public func countPickedUpParcelsPruned(by policy: PickedUpRetentionPolicy) throws -> Int {
        guard let targetDays = policy.retentionDays else { return 0 }
        let parcels = try readParcelsFromDisk()
        let retained = filterRetained(parcels, retentionDays: targetDays, relativeTo: now())
        return max(0, parcels.count - retained.count)
    }

    public func add(
        _ drafts: [ParsedParcelDraft],
        source: ParcelSource
    ) throws -> AddParcelsResult {
        guard !drafts.isEmpty else {
            return AddParcelsResult()
        }
        guard drafts.allSatisfy(\.isValid) else {
            throw ParcelStoreError.invalidParcel
        }

        var parcels = try load()
        let deduplicator = ParcelDeduplicator()
        let classified = deduplicator.classify(drafts, against: parcels)
        let timestamp = now()

        var addedIDs: [UUID] = []
        var updatedIDs: [UUID] = []
        var skippedDuplicateCount = 0
        var firstAffectedID: UUID?

        for item in classified {
            switch item.kind {
            case .new:
                let parcel = item.draft.makeParcel(source: source, now: timestamp)
                parcels.append(parcel)
                addedIDs.append(parcel.id)
                if firstAffectedID == nil {
                    firstAffectedID = parcel.id
                }
            case let .upgradeTrackingOnly(existingID):
                guard let index = parcels.firstIndex(where: { $0.id == existingID }) else {
                    continue
                }
                let merged = deduplicator.merge(item.draft, into: parcels[index], updatedAt: timestamp)
                parcels[index] = merged
                if !addedIDs.contains(existingID), !updatedIDs.contains(existingID) {
                    updatedIDs.append(existingID)
                }
                if firstAffectedID == nil {
                    firstAffectedID = existingID
                }
            case .duplicate:
                skippedDuplicateCount += 1
            }
        }

        if !addedIDs.isEmpty || !updatedIDs.isEmpty {
            try saveParcelsToDisk(parcels)
        }

        let byID = Dictionary(parcels.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let added = addedIDs.compactMap { byID[$0] }
        let updated = updatedIDs.compactMap { byID[$0] }

        return AddParcelsResult(
            added: added,
            updated: updated,
            skippedDuplicateCount: skippedDuplicateCount,
            firstAffectedID: firstAffectedID
        )
    }

    /// Merges synced remote locker parcels into the local store, enriching matching pending entries
    /// when remote metadata (cabinet name, MAC, site ID, or tracking number) was missing locally,
    /// and promoting matched pending locker parcels to `source == .synced` once confirmed remotely.
    /// When `markMissingSyncedLockerParcelsPickedUp` is true (only safe when remote fetch completed
    /// with `code == 1` and without pagination truncation), pending `source == .synced` locker parcels
    /// absent from `drafts` are marked picked up.
    /// When `baselineParcels` (a snapshot taken before the remote fetch started) is provided,
    /// parcels that existed as pending at sync start and were deleted, marked picked up, or edited
    /// locally while the sync was in flight are never recreated or overwritten by stale sync data.
    public func syncSyncedParcels(
        _ drafts: [ParsedParcelDraft],
        markMissingSyncedLockerParcelsPickedUp: Bool = false,
        baselineParcels: [Parcel]? = nil
    ) throws -> AddParcelsResult {
        let validDrafts = drafts.filter(\.isValid)
        if validDrafts.isEmpty, !markMissingSyncedLockerParcelsPickedUp {
            return AddParcelsResult()
        }

        var parcels = try load()
        let initialDiskByID = Dictionary(parcels.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let initialDiskPending = parcels.filter(\.isPending)
        let deduplicator = ParcelDeduplicator()
        let timestamp = now()
        let baselineByID = baselineParcels.map {
            Dictionary($0.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        }
        let baselinePending = baselineParcels?.filter(\.isPending)
        let baselineContestedIDs = baselinePending.map {
            Self.contestedExistingIDs(for: validDrafts, against: $0)
        } ?? []
        let diskContestedIDs = Self.contestedExistingIDs(for: validDrafts, against: initialDiskPending)

        var addedIDs: [UUID] = []
        var updatedIDs: [UUID] = []
        var matchedParcelIDs: Set<UUID> = baselineContestedIDs.union(diskContestedIDs)
        var skippedDuplicateCount = 0
        var markedPickedUpCount = 0
        var firstAffectedID: UUID?

        for draft in validDrafts {
            var resolvedOutcome: SyncMatchOutcome?

            if let baselinePending, let baselineByID {
                let baselineOutcome = Self.matchSyncedDraft(
                    draft,
                    against: baselinePending,
                    excluding: baselineContestedIDs
                )
                switch baselineOutcome {
                case .new:
                    resolvedOutcome = nil
                case let .ambiguous(protectedIDs):
                    // Ambiguous match in baseline -> fail closed: never overwrite, never duplicate,
                    // and protect ambiguous candidates from being falsely marked picked up.
                    matchedParcelIDs.formUnion(protectedIDs)
                    skippedDuplicateCount += 1
                    continue
                case let .unique(baselineKind):
                    let baselineMatchedID = baselineKind.existingID
                    if let baselineParcel = baselineByID[baselineMatchedID] {
                        guard let diskParcel = initialDiskByID[baselineMatchedID] else {
                            // Deleted locally while this sync was in flight -> never recreate.
                            skippedDuplicateCount += 1
                            continue
                        }
                        guard diskParcel.isPending else {
                            // Marked picked up locally while this sync was in flight -> never duplicate/resurrect.
                            skippedDuplicateCount += 1
                            continue
                        }
                        if Self.hasLocalChanges(diskParcel, since: baselineParcel) {
                            // Modified locally (e.g. manual rename, cabinet switch, or note edit)
                            // while this sync was in flight -> preserve local state and do not mark missing.
                            matchedParcelIDs.insert(baselineMatchedID)
                            skippedDuplicateCount += 1
                            continue
                        }
                        // Reuse the uniquely matched, cabinet-verified baseline ID directly instead
                        // of re-classifying across all current parcels by pickup code.
                        resolvedOutcome = baselineOutcome
                    }
                }
            }

            let finalOutcome = resolvedOutcome ?? Self.matchSyncedDraft(
                draft,
                against: parcels.filter(\.isPending),
                excluding: diskContestedIDs
            )
            switch finalOutcome {
            case .new:
                let parcel = draft.makeParcel(source: .synced, now: timestamp)
                parcels.append(parcel)
                addedIDs.append(parcel.id)
                matchedParcelIDs.insert(parcel.id)
                if firstAffectedID == nil {
                    firstAffectedID = parcel.id
                }
            case let .ambiguous(protectedIDs):
                matchedParcelIDs.formUnion(protectedIDs)
                skippedDuplicateCount += 1
            case let .unique(kind):
                let existingID = kind.existingID
                if resolvedOutcome == nil,
                   let baselineByID,
                   let baselineParcel = baselineByID[existingID],
                   let diskParcel = initialDiskByID[existingID],
                   Self.hasLocalChanges(diskParcel, since: baselineParcel)
                {
                    // Existing parcel was unmatchable/contested in baseline, then edited locally
                    // mid-flight into a matching target -> preserve the local edit without duplicating.
                    matchedParcelIDs.insert(existingID)
                    skippedDuplicateCount += 1
                    continue
                }
                switch kind {
                case let .upgradeTrackingOnly(existingID):
                    guard let index = parcels.firstIndex(where: { $0.id == existingID }) else {
                        skippedDuplicateCount += 1
                        continue
                    }
                    let existing = parcels[index]
                    guard !Self.hasConflictingLockerTarget(existing: existing, incoming: draft) else {
                        skippedDuplicateCount += 1
                        continue
                    }
                    var merged = Self.mergeSyncedDraft(
                        draft,
                        into: existing,
                        deduplicator: deduplicator,
                        updatedAt: timestamp
                    )
                    if merged.channel == .locker {
                        merged.source = .synced
                    }
                    parcels[index] = merged
                    matchedParcelIDs.insert(existingID)
                    if !addedIDs.contains(existingID), !updatedIDs.contains(existingID) {
                        updatedIDs.append(existingID)
                    }
                    if firstAffectedID == nil {
                        firstAffectedID = existingID
                    }
                case let .duplicate(existingID):
                    guard let index = parcels.firstIndex(where: { $0.id == existingID }) else {
                        skippedDuplicateCount += 1
                        continue
                    }
                    let existing = parcels[index]
                    guard !Self.hasConflictingLockerTarget(existing: existing, incoming: draft) else {
                        skippedDuplicateCount += 1
                        continue
                    }
                    matchedParcelIDs.insert(existingID)
                    var merged = Self.mergeSyncedDraft(
                        draft,
                        into: existing,
                        deduplicator: deduplicator,
                        updatedAt: timestamp
                    )
                    if merged.channel == .locker, existing.isPending {
                        merged.source = .synced
                    }
                    let changedMetadata = merged.stationLabel != existing.stationLabel
                        || merged.trackingNumber != existing.trackingNumber
                        || merged.lockerMAC != existing.lockerMAC
                        || merged.lockerSiteID != existing.lockerSiteID
                        || merged.channel != existing.channel
                        || merged.pickupCode != existing.pickupCode
                        || merged.source != existing.source
                    if changedMetadata {
                        parcels[index] = merged
                        if !addedIDs.contains(existingID), !updatedIDs.contains(existingID) {
                            updatedIDs.append(existingID)
                        }
                        if firstAffectedID == nil {
                            firstAffectedID = existingID
                        }
                    } else {
                        skippedDuplicateCount += 1
                    }
                }
            }
        }

        if markMissingSyncedLockerParcelsPickedUp {
            for index in parcels.indices {
                let parcel = parcels[index]
                guard parcel.isPending,
                      parcel.direction == .pickup,
                      parcel.source == .synced,
                      parcel.channel == .locker,
                      !matchedParcelIDs.contains(parcel.id)
                else { continue }

                if let baselineByID {
                    guard let baselineParcel = baselineByID[parcel.id],
                          let diskParcel = initialDiskByID[parcel.id],
                          !Self.hasLocalChanges(diskParcel, since: baselineParcel)
                    else {
                        continue
                    }
                }

                parcels[index].status = .pickedUp(at: timestamp)
                parcels[index].updatedAt = timestamp
                markedPickedUpCount += 1
            }
        }

        if !addedIDs.isEmpty || !updatedIDs.isEmpty || markedPickedUpCount > 0 {
            try saveParcelsToDisk(parcels)
        }

        let byID = Dictionary(parcels.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let added = addedIDs.compactMap { byID[$0] }
        let updated = updatedIDs.compactMap { byID[$0] }

        return AddParcelsResult(
            added: added,
            updated: updated,
            skippedDuplicateCount: skippedDuplicateCount,
            markedPickedUpCount: markedPickedUpCount,
            firstAffectedID: firstAffectedID
        )
    }

    /// Conditionally updates only `stationLabel` on an existing pending locker parcel
    /// when its persisted locker target and label still match the snapshot used for
    /// resolution. Never alters `lockerMAC`, `lockerSiteID`, `note`, `pickupCode`,
    /// `trackingNumber`, or `status`, and never recreates a deleted record.
    @discardableResult
    public func reconcileStationLabel(
        id: UUID,
        expectedStationLabel: String,
        expectedLockerMAC: String,
        expectedLockerSiteID: String,
        resolvedLabel: String
    ) throws -> Parcel? {
        let cleanResolved = resolvedLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanResolved.isEmpty else { return nil }

        let expectedLabel = expectedStationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedMAC = expectedLockerMAC.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedSite = expectedLockerSiteID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expectedMAC.isEmpty || !expectedSite.isEmpty else { return nil }

        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        let current = parcels[index]
        let currentMAC = current.lockerMAC.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentSite = current.lockerSiteID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.isPending,
              current.direction == .pickup,
              current.channel == .locker,
              current.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines) == expectedLabel,
              currentMAC.caseInsensitiveCompare(expectedMAC) == .orderedSame,
              currentSite == expectedSite,
              current.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines) != cleanResolved
        else {
            return nil
        }

        parcels[index].stationLabel = cleanResolved
        parcels[index].updatedAt = now()
        try saveParcelsToDisk(parcels)
        return parcels[index]
    }

    @discardableResult
    public func update(_ parcel: Parcel) throws -> [Parcel] {
        guard parcel.isValid else {
            throw ParcelStoreError.invalidParcel
        }

        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == parcel.id }) else {
            throw ParcelStoreError.parcelNotFound(parcel.id)
        }

        var updated = parcel.trimmed()
        updated.updatedAt = now()
        parcels[index] = updated

        try saveParcelsToDisk(parcels)
        return parcels
    }

    @discardableResult
    public func markPickedUp(id: UUID) throws -> [Parcel] {
        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == id }) else {
            throw ParcelStoreError.parcelNotFound(id)
        }

        let timestamp = now()
        parcels[index].status = .pickedUp(at: timestamp)
        parcels[index].updatedAt = timestamp

        try saveParcelsToDisk(parcels)
        return parcels
    }

    @discardableResult
    public func restoreToPending(id: UUID) throws -> [Parcel] {
        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == id }) else {
            throw ParcelStoreError.parcelNotFound(id)
        }

        parcels[index].status = .pending
        parcels[index].updatedAt = now()

        try saveParcelsToDisk(parcels)
        return parcels
    }

    /// Single source of truth for editing persisted parcels (used by EditParcelViewController
    /// and Dashboard context-menu category switches). Reloads the latest disk row, applies
    /// editable fields, and clears stale locker targets / synced status when appropriate.
    @discardableResult
    public func updateEditableFields(
        id: UUID,
        direction: ParcelDirection,
        channel: PickupChannel,
        pickupCode: String,
        trackingNumber: String,
        stationLabel: String,
        note: String
    ) throws -> (updated: Parcel, parcels: [Parcel]) {
        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == id }) else {
            throw ParcelStoreError.parcelNotFound(id)
        }

        let updated = parcels[index].applyingEditableFields(
            direction: direction,
            channel: channel,
            pickupCode: pickupCode,
            trackingNumber: trackingNumber,
            stationLabel: stationLabel,
            note: note,
            updatedAt: now()
        )
        guard updated.isValid else {
            throw ParcelStoreError.invalidParcel
        }

        parcels[index] = updated
        try saveParcelsToDisk(parcels)
        return (updated, parcels)
    }

    @discardableResult
    public func restoreStatus(id: UUID, status: ParcelStatus) throws -> [Parcel] {
        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == id }) else {
            throw ParcelStoreError.parcelNotFound(id)
        }

        let currentDate = now()
        parcels[index].status = status
        parcels[index].updatedAt = currentDate

        let retained = filterRetained(
            parcels,
            retentionDays: currentRetentionDays,
            relativeTo: currentDate
        )
        try saveParcelsToDisk(retained)
        return retained
    }

    @discardableResult
    public func restoreDeleted(_ parcel: Parcel) throws -> [Parcel] {
        let normalized = parcel.trimmed()
        guard normalized.isValid else {
            throw ParcelStoreError.invalidParcel
        }

        var parcels = try load()
        if parcels.contains(where: { $0.id == normalized.id }) {
            return parcels
        }

        let currentDate = now()
        parcels.append(normalized)
        let retained = filterRetained(
            parcels,
            retentionDays: currentRetentionDays,
            relativeTo: currentDate
        )
        if retained.contains(where: { $0.id == normalized.id }) {
            try saveParcelsToDisk(retained)
        }
        return retained
    }

    @discardableResult
    public func delete(id: UUID) throws -> [Parcel] {
        var parcels = try load()
        guard let index = parcels.firstIndex(where: { $0.id == id }) else {
            throw ParcelStoreError.parcelNotFound(id)
        }

        parcels.remove(at: index)
        try saveParcelsToDisk(parcels)
        return parcels
    }
}

// MARK: - Locker Target Identity

public extension ParcelStore {
    /// Returns `true` when an existing locker target cannot be proven to match an incoming
    /// candidate. When an existing target is already set, at least one locker identifier
    /// (`lockerMAC` or `lockerSiteID`) must be present on both sides and equal, and any
    /// other shared identifier must not disagree.
    static func hasConflictingLockerTarget(
        existingMAC: String,
        existingSiteID: String,
        incomingMAC: String,
        incomingSiteID: String
    ) -> Bool {
        switch lockerTargetRelation(
            existingMAC: existingMAC,
            existingSiteID: existingSiteID,
            incomingMAC: incomingMAC,
            incomingSiteID: incomingSiteID
        ) {
        case .provenMatch, .existingUntargeted:
            false
        case .provenDifferent, .unverifiable:
            true
        }
    }
}

// MARK: - Sync Helpers

private extension ParcelStore {
    enum LockerTargetRelation {
        /// Both sides carry targets, share at least one equal identifier (MAC or siteID),
        /// and do not disagree on any shared identifier.
        case provenMatch
        /// Existing parcel has no locker target yet and may be enriched by incoming sync data.
        case existingUntargeted
        /// Both sides carry the same identifier type with different values (definitely different cabinets).
        case provenDifferent
        /// Existing parcel has a locker target, but no shared identifier exists on both sides.
        case unverifiable
    }

    enum SyncMatchKind {
        case upgradeTrackingOnly(existingID: UUID)
        case duplicate(existingID: UUID)

        var existingID: UUID {
            switch self {
            case let .upgradeTrackingOnly(existingID), let .duplicate(existingID):
                existingID
            }
        }
    }

    enum SyncMatchOutcome {
        case new
        case unique(SyncMatchKind)
        case ambiguous(protectedIDs: [UUID])
    }

    static func lockerTargetRelation(
        existingMAC: String,
        existingSiteID: String,
        incomingMAC: String,
        incomingSiteID: String
    ) -> LockerTargetRelation {
        let cleanExistingMAC = YixiaojiResponseParser.cleanMAC(existingMAC)
        let cleanIncomingMAC = YixiaojiResponseParser.cleanMAC(incomingMAC)
        let cleanExistingSite = YixiaojiResponseParser.cleanSiteID(existingSiteID)
        let cleanIncomingSite = YixiaojiResponseParser.cleanSiteID(incomingSiteID)

        let existingHasTarget = !cleanExistingMAC.isEmpty || !cleanExistingSite.isEmpty
        guard existingHasTarget else { return .existingUntargeted }

        let incomingHasTarget = !cleanIncomingMAC.isEmpty || !cleanIncomingSite.isEmpty
        guard incomingHasTarget else { return .unverifiable }

        let macsBothPresent = !cleanExistingMAC.isEmpty && !cleanIncomingMAC.isEmpty
        if macsBothPresent,
           cleanExistingMAC.caseInsensitiveCompare(cleanIncomingMAC) != .orderedSame
        {
            return .provenDifferent
        }

        let sitesBothPresent = !cleanExistingSite.isEmpty && !cleanIncomingSite.isEmpty
        if sitesBothPresent, cleanExistingSite != cleanIncomingSite {
            return .provenDifferent
        }

        if macsBothPresent || sitesBothPresent {
            return .provenMatch
        }

        return .unverifiable
    }

    static func contestedExistingIDs(
        for drafts: [ParsedParcelDraft],
        against pending: [Parcel]
    ) -> Set<UUID> {
        guard drafts.count > 1, !pending.isEmpty else { return [] }

        var contested: Set<UUID> = []
        for existing in pending {
            let claimingDrafts = drafts.filter { isDraftCompatibleForClaiming($0, existing: existing) }
            guard claimingDrafts.count > 1 else { continue }

            var hasDistinctCompetitors = false
            outer: for i in 0 ..< (claimingDrafts.count - 1) {
                for j in (i + 1) ..< claimingDrafts.count {
                    if !areSameRemoteIdentity(claimingDrafts[i], claimingDrafts[j]) {
                        hasDistinctCompetitors = true
                        break outer
                    }
                }
            }
            if hasDistinctCompetitors {
                contested.insert(existing.id)
            }
        }
        return contested
    }

    static func isDraftCompatibleForClaiming(
        _ draft: ParsedParcelDraft,
        existing: Parcel
    ) -> Bool {
        guard draft.isValid,
              draft.direction == .pickup,
              existing.isPending,
              existing.direction == .pickup
        else { return false }

        let matchesByPickupCode: Bool = {
            guard draft.hasPickupCode,
                  existing.hasPickupCode,
                  existing.channel == draft.channel,
                  existing.normalizedPickupCode == draft.normalizedPickupCode
            else { return false }

            if draft.hasTrackingNumber,
               existing.hasTrackingNumber,
               draft.normalizedTrackingNumber != existing.normalizedTrackingNumber
            {
                return false
            }
            return true
        }()

        let matchesByTrackingNumber = draft.hasTrackingNumber
            && existing.hasTrackingNumber
            && existing.normalizedTrackingNumber == draft.normalizedTrackingNumber

        guard matchesByPickupCode || matchesByTrackingNumber else { return false }

        switch lockerTargetRelation(
            existingMAC: existing.lockerMAC,
            existingSiteID: existing.lockerSiteID,
            incomingMAC: draft.lockerMAC,
            incomingSiteID: draft.lockerSiteID
        ) {
        case .provenMatch, .existingUntargeted:
            return true
        case .provenDifferent, .unverifiable:
            return false
        }
    }

    /// Returns `true` only when two drafts in the same sync batch can be proven to describe the
    /// same remote parcel rather than distinct parcels competing for an under-specified local row.
    static func areSameRemoteIdentity(
        _ lhs: ParsedParcelDraft,
        _ rhs: ParsedParcelDraft
    ) -> Bool {
        guard lhs.channel == rhs.channel, lhs.direction == rhs.direction else { return false }

        if lhs.hasTrackingNumber, rhs.hasTrackingNumber,
           lhs.normalizedTrackingNumber != rhs.normalizedTrackingNumber
        {
            return false
        }

        if lhs.hasPickupCode, rhs.hasPickupCode,
           lhs.normalizedPickupCode != rhs.normalizedPickupCode
        {
            return false
        }

        let sharesPickupCode = lhs.hasPickupCode && rhs.hasPickupCode
            && lhs.normalizedPickupCode == rhs.normalizedPickupCode
        let sharesTracking = lhs.hasTrackingNumber && rhs.hasTrackingNumber
            && lhs.normalizedTrackingNumber == rhs.normalizedTrackingNumber
        guard sharesPickupCode || sharesTracking else { return false }

        let lhsHasTarget = !YixiaojiResponseParser.cleanMAC(lhs.lockerMAC).isEmpty
            || !YixiaojiResponseParser.cleanSiteID(lhs.lockerSiteID).isEmpty
        let rhsHasTarget = !YixiaojiResponseParser.cleanMAC(rhs.lockerMAC).isEmpty
            || !YixiaojiResponseParser.cleanSiteID(rhs.lockerSiteID).isEmpty

        if lhsHasTarget, rhsHasTarget {
            return lockerTargetRelation(
                existingMAC: lhs.lockerMAC,
                existingSiteID: lhs.lockerSiteID,
                incomingMAC: rhs.lockerMAC,
                incomingSiteID: rhs.lockerSiteID
            ) == .provenMatch
        }

        return !lhsHasTarget && !rhsHasTarget
    }

    static func matchSyncedDraft(
        _ draft: ParsedParcelDraft,
        against pending: [Parcel],
        excluding excludedIDs: Set<UUID> = []
    ) -> SyncMatchOutcome {
        guard draft.isValid, draft.direction == .pickup else { return .new }
        let eligiblePending = excludedIDs.isEmpty
            ? pending
            : pending.filter { !excludedIDs.contains($0.id) }

        if draft.hasPickupCode {
            let pickupMatches: [(parcel: Parcel, kind: SyncMatchKind)] = eligiblePending.compactMap { candidate in
                guard candidate.hasPickupCode,
                      candidate.direction == .pickup,
                      candidate.channel == draft.channel,
                      candidate.normalizedPickupCode == draft.normalizedPickupCode
                else { return nil }

                if draft.hasTrackingNumber,
                   candidate.hasTrackingNumber,
                   draft.normalizedTrackingNumber != candidate.normalizedTrackingNumber
                {
                    return nil
                }
                return (candidate, .duplicate(existingID: candidate.id))
            }
            if let resolved = resolveSyncCandidates(pickupMatches, draft: draft) {
                return resolved
            }
        }

        if draft.hasTrackingNumber {
            let trackingMatches: [(parcel: Parcel, kind: SyncMatchKind)] = eligiblePending.compactMap { candidate in
                guard candidate.hasTrackingNumber,
                      candidate.direction == .pickup,
                      candidate.normalizedTrackingNumber == draft.normalizedTrackingNumber
                else { return nil }

                let kind: SyncMatchKind = (candidate.isTrackingOnly && draft.hasPickupCode)
                    ? .upgradeTrackingOnly(existingID: candidate.id)
                    : .duplicate(existingID: candidate.id)
                return (candidate, kind)
            }
            if let resolved = resolveSyncCandidates(trackingMatches, draft: draft) {
                return resolved
            }
        }

        return .new
    }

    static func resolveSyncCandidates(
        _ matches: [(parcel: Parcel, kind: SyncMatchKind)],
        draft: ParsedParcelDraft
    ) -> SyncMatchOutcome? {
        guard !matches.isEmpty else { return nil }

        var provenMatches: [(parcel: Parcel, kind: SyncMatchKind)] = []
        var untargetedMatches: [(parcel: Parcel, kind: SyncMatchKind)] = []
        var unverifiableMatches: [(parcel: Parcel, kind: SyncMatchKind)] = []

        for match in matches {
            let relation = lockerTargetRelation(
                existingMAC: match.parcel.lockerMAC,
                existingSiteID: match.parcel.lockerSiteID,
                incomingMAC: draft.lockerMAC,
                incomingSiteID: draft.lockerSiteID
            )
            switch relation {
            case .provenMatch:
                provenMatches.append(match)
            case .existingUntargeted:
                untargetedMatches.append(match)
            case .unverifiable:
                unverifiableMatches.append(match)
            case .provenDifferent:
                break
            }
        }

        if provenMatches.count == 1 {
            return .unique(provenMatches[0].kind)
        }
        if provenMatches.count > 1 {
            if draft.hasTrackingNumber {
                let exactTracking = provenMatches.filter {
                    $0.parcel.hasTrackingNumber
                        && $0.parcel.normalizedTrackingNumber == draft.normalizedTrackingNumber
                }
                if exactTracking.count == 1 {
                    return .unique(exactTracking[0].kind)
                }
            }
            return .ambiguous(protectedIDs: provenMatches.map(\.parcel.id))
        }

        if !unverifiableMatches.isEmpty {
            return .ambiguous(protectedIDs: (unverifiableMatches + untargetedMatches).map(\.parcel.id))
        }

        if untargetedMatches.count == 1 {
            return .unique(untargetedMatches[0].kind)
        }
        if untargetedMatches.count > 1 {
            if draft.hasTrackingNumber {
                let exactTracking = untargetedMatches.filter {
                    $0.parcel.hasTrackingNumber
                        && $0.parcel.normalizedTrackingNumber == draft.normalizedTrackingNumber
                }
                if exactTracking.count == 1 {
                    return .unique(exactTracking[0].kind)
                }
            }
            return .ambiguous(protectedIDs: untargetedMatches.map(\.parcel.id))
        }

        return nil
    }

    /// Compares semantic parcel fields rather than `createdAt`/`updatedAt` so ISO-8601
    /// millisecond truncation on unrelated disk saves never looks like a local edit.
    static func hasLocalChanges(_ current: Parcel, since baseline: Parcel) -> Bool {
        current.direction != baseline.direction
            || current.pickupCode != baseline.pickupCode
            || current.trackingNumber != baseline.trackingNumber
            || current.channel != baseline.channel
            || current.stationLabel != baseline.stationLabel
            || current.note != baseline.note
            || current.lockerMAC != baseline.lockerMAC
            || current.lockerSiteID != baseline.lockerSiteID
            || current.isPending != baseline.isPending
            || current.source != baseline.source
    }

    func filterRetained(
        _ parcels: [Parcel],
        retentionDays: Int?,
        relativeTo currentDate: Date
    ) -> [Parcel] {
        guard let retentionDays else {
            return parcels
        }
        let clampedDays = max(0, retentionDays)
        let rawCutoff = currentDate.addingTimeInterval(-TimeInterval(clampedDays) * 86400)
        // Align with millisecond precision of ISO-8601 persistence so sub-ms truncation
        // never prematurely prunes an exact retention-boundary timestamp.
        let cutoff = Date(timeIntervalSince1970: floor(rawCutoff.timeIntervalSince1970 * 1000) / 1000)
        return parcels.filter { parcel in
            guard let pickedUpAt = parcel.pickedUpAt else { return true }
            return pickedUpAt >= cutoff
        }
    }

    static func hasConflictingLockerTarget(existing: Parcel, incoming: ParsedParcelDraft) -> Bool {
        hasConflictingLockerTarget(
            existingMAC: existing.lockerMAC,
            existingSiteID: existing.lockerSiteID,
            incomingMAC: incoming.lockerMAC,
            incomingSiteID: incoming.lockerSiteID
        )
    }

    static func mergeSyncedDraft(
        _ draft: ParsedParcelDraft,
        into existing: Parcel,
        deduplicator: ParcelDeduplicator,
        updatedAt: Date
    ) -> Parcel {
        var merged = deduplicator.merge(draft, into: existing, updatedAt: updatedAt)
        let existingMAC = existing.lockerMAC.trimmingCharacters(in: .whitespacesAndNewlines)
        if !existingMAC.isEmpty {
            merged.lockerMAC = existingMAC
        }
        let existingSite = existing.lockerSiteID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !existingSite.isEmpty {
            merged.lockerSiteID = existingSite
        }
        return merged
    }
}

// MARK: - Persistence Envelope

private extension ParcelStore {
    struct Document: Codable, Sendable {
        var schemaVersion: Int
        var parcels: [Parcel]
    }

    func readParcelsFromDisk() throws -> [Parcel] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw ParcelStoreError.ioFailure(error.localizedDescription)
        }

        let document: Document
        do {
            document = try Self.makeDecoder().decode(Document.self, from: data)
        } catch {
            throw ParcelStoreError.corruptedData(error.localizedDescription)
        }

        guard document.schemaVersion == Self.currentSchemaVersion else {
            throw ParcelStoreError.corruptedData("Unsupported schema version: \(document.schemaVersion)")
        }

        let uniqueIDs = Set(document.parcels.map(\.id))
        guard uniqueIDs.count == document.parcels.count else {
            throw ParcelStoreError.corruptedData("Duplicate parcel IDs found in store")
        }

        return document.parcels
    }

    func saveParcelsToDisk(_ parcels: [Parcel]) throws {
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let document = Document(schemaVersion: Self.currentSchemaVersion, parcels: parcels)
            let data = try Self.makeEncoder().encode(document)
            try data.write(to: fileURL, options: .atomic)
        } catch let error as ParcelStoreError {
            throw error
        } catch {
            throw ParcelStoreError.ioFailure(error.localizedDescription)
        }
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)

            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(string) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(string) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date string: \(string)"
            )
        }
        return decoder
    }
}
