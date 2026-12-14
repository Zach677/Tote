import Core
import UIKit

final class LockerUnlockViewController: UIViewController {
    enum UnlockState: Equatable {
        case ready
        case unlocking
        case opened(compartment: String, message: String)
        case unconfirmed(message: String)
        case paymentRequired(message: String, amount: String, overdueDays: String)
        case failed(message: String, isSessionExpired: Bool)
    }

    let dependencies: AppDependencies
    private(set) var parcel: Parcel
    var onParcelUpdated: (Parcel) -> Void = { _ in }
    var onParcelDeleted: (Parcel) -> Void = { _ in }
    var onMarkPickedUp: (Parcel.ID) -> Void = { _ in }

    private(set) var unlockState: UnlockState = .ready
    private(set) var selectedCabinetName: String
    private(set) var selectedCabinetMAC: String
    private(set) var selectedSiteID: String
    private(set) var availableCabinets: [YixiaojiCabinet] = []
    private(set) var isLoadingCabinets = false
    private(set) var didAutoMatchCabinet = false
    private(set) var isCabinetNameVerified = false
    private(set) var isUsingLastSelectedCabinet = false
    private var userSelectedCabinetManually = false
    private var lookupGeneration = 0
    private var shouldReloadLookupOnAppear = false

    let scrollView = UIScrollView()
    let contentStack = UIStackView()

    let codeSectionView = UIView()
    let codeEyebrowLabel = UILabel()
    let codeRowStack = UIStackView()
    let codeLabel = UILabel()
    let copyButton = UIButton(type: .system)
    let codeMetaLabel = UILabel()
    let codeHairline = HairlineView()

    let cabinetBar = UIView()
    let cabinetValueLabel = UILabel()
    let cabinetStatusLabel = UILabel()
    let cabinetPickerButton = UIButton(type: .system)

    let stageView = UIView()
    let stageStatusStack = UIStackView()
    let stageDotView = UIView()
    let stageTitleLabel = UILabel()
    let stageHeroLabel = UILabel()
    let stageMessageLabel = UILabel()

    let primaryButton = UIButton(type: .system)
    let secondaryButton = UIButton(type: .system)

    private var lookupTask: Task<Void, Never>?
    private var unlockTask: Task<Void, Never>?
    private var copyResetTask: Task<Void, Never>?

    var hasExplicitCabinetTarget: Bool {
        !selectedCabinetMAC.isEmpty || !selectedSiteID.isEmpty
    }

    var canUnlock: Bool {
        dependencies.yixiaoji.currentSession != nil
            && !isLoadingCabinets
            && hasExplicitCabinetTarget
    }

    init(parcel: Parcel, dependencies: AppDependencies) {
        self.parcel = parcel
        self.dependencies = dependencies
        selectedCabinetName = parcel.stationLabel
        selectedCabinetMAC = parcel.lockerMAC
        selectedSiteID = parcel.lockerSiteID
        didAutoMatchCabinet = !parcel.lockerMAC.isEmpty
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        lookupTask?.cancel()
        unlockTask?.cancel()
        copyResetTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = TotePalette.paper
        configureNavigationBar()
        configureLayout()
        render()

        if dependencies.yixiaoji.currentSession != nil {
            startInitialLookupTask()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if shouldReloadLookupOnAppear,
           dependencies.yixiaoji.currentSession != nil,
           availableCabinets.isEmpty,
           !isLoadingCabinets,
           unlockState != .unlocking
        {
            shouldReloadLookupOnAppear = false
            startInitialLookupTask()
        }
    }

    func startInitialLookupTask() {
        shouldReloadLookupOnAppear = false
        lookupTask?.cancel()
        lookupTask = Task { [weak self] in
            await self?.performInitialLookup()
        }
    }

    func cancelInFlightLookup() {
        lookupTask?.cancel()
        lookupTask = nil
        lookupGeneration += 1
        if isLoadingCabinets {
            isLoadingCabinets = false
            render()
        }
    }

    func performInitialLookup() async {
        guard dependencies.yixiaoji.currentSession != nil else { return }

        lookupGeneration += 1
        let generation = lookupGeneration
        let expectedCode = parcel.normalizedPickupCode
        let expectedDirection = parcel.direction
        let expectedChannel = parcel.channel
        guard expectedDirection == .pickup, expectedChannel == .locker, !expectedCode.isEmpty else {
            return
        }

        isLoadingCabinets = true
        render()

        defer {
            if lookupGeneration == generation {
                isLoadingCabinets = false
                render()
            }
        }

        if !userSelectedCabinetManually, selectedCabinetMAC.isEmpty, parcel.hasPickupCode {
            let initialLabel = selectedCabinetName
            let initialMAC = selectedCabinetMAC
            let initialSiteID = selectedSiteID
            let searchMatches = await (try? dependencies.yixiaoji.searchParcels(keyword: parcel.pickupCode)) ?? []
            guard !Task.isCancelled, lookupGeneration == generation else { return }

            if !userSelectedCabinetManually, selectedCabinetMAC.isEmpty,
               let bestMatch = findBestRemoteMatch(in: searchMatches, expectedCode: expectedCode)
            {
                applyMatchedRemoteParcel(
                    bestMatch,
                    expectedCode: expectedCode,
                    expectedLabel: initialLabel,
                    expectedMAC: initialMAC,
                    expectedSiteID: initialSiteID
                )
            } else if !userSelectedCabinetManually, selectedCabinetMAC.isEmpty,
                      let pendingBatch = try? await dependencies.yixiaoji.fetchPendingParcels(),
                      !Task.isCancelled, lookupGeneration == generation,
                      !userSelectedCabinetManually, selectedCabinetMAC.isEmpty,
                      let bestMatch = findBestRemoteMatch(in: pendingBatch.parcels, expectedCode: expectedCode)
            {
                applyMatchedRemoteParcel(
                    bestMatch,
                    expectedCode: expectedCode,
                    expectedLabel: initialLabel,
                    expectedMAC: initialMAC,
                    expectedSiteID: initialSiteID
                )
            }
        }

        let snapshotLabel = selectedCabinetName
        let snapshotMAC = selectedCabinetMAC
        let snapshotSiteID = selectedSiteID

        if let cabinets = try? await dependencies.yixiaoji.fetchCabinets(keyword: "") {
            guard !Task.isCancelled, lookupGeneration == generation else { return }
            availableCabinets = cabinets

            if !userSelectedCabinetManually,
               selectedCabinetMAC == snapshotMAC,
               selectedSiteID == snapshotSiteID,
               selectedCabinetName == snapshotLabel
            {
                if hasExplicitCabinetTarget {
                    if let matched = YixiaojiCabinetResolver.resolve(
                        mac: snapshotMAC,
                        siteID: snapshotSiteID,
                        in: cabinets
                    ) {
                        reconcileResolvedCabinetName(
                            matched.name,
                            expectedCode: expectedCode,
                            expectedLabel: snapshotLabel,
                            expectedMAC: snapshotMAC,
                            expectedSiteID: snapshotSiteID
                        )
                    } else {
                        isCabinetNameVerified = false
                    }
                } else if let last = dependencies.yixiaoji.lastSelectedCabinet {
                    let resolvedLast = YixiaojiCabinetResolver.resolve(
                        mac: last.mac,
                        siteID: last.id,
                        in: cabinets
                    ) ?? last
                    selectedCabinetName = resolvedLast.name
                    selectedCabinetMAC = last.mac
                    selectedSiteID = last.id
                    isUsingLastSelectedCabinet = true
                    isCabinetNameVerified = !resolvedLast.name.isEmpty
                }
            }
        }
    }

    func selectCabinet(_ cabinet: YixiaojiCabinet) {
        userSelectedCabinetManually = true
        isUsingLastSelectedCabinet = false
        selectedCabinetName = cabinet.name
        selectedCabinetMAC = cabinet.mac
        selectedSiteID = cabinet.id
        didAutoMatchCabinet = false
        isCabinetNameVerified = !cabinet.name.isEmpty
        dependencies.yixiaoji.lastSelectedCabinet = cabinet

        persistManualCabinetSelection(cabinet, expectedCode: parcel.normalizedPickupCode)

        if case .failed = unlockState {
            unlockState = .ready
        }
        render()
    }

    func performUnlock() async {
        guard dependencies.yixiaoji.currentSession != nil else {
            pushLogin()
            return
        }
        guard canUnlock, unlockState != .unlocking else { return }

        unlockState = .unlocking
        render()

        do {
            let result = try await dependencies.yixiaoji.unlockParcel(
                code: parcel.pickupCode,
                cabinetMAC: selectedCabinetMAC.isEmpty ? nil : selectedCabinetMAC,
                siteID: selectedSiteID.isEmpty ? nil : selectedSiteID
            )
            switch result {
            case let .opened(compartment, message, _):
                unlockState = .opened(compartment: compartment, message: message)
                UINotificationFeedbackGenerator(view: view).notificationOccurred(.success)
            case let .paymentRequired(message, amount, overdueDays):
                unlockState = .paymentRequired(message: message, amount: amount, overdueDays: overdueDays)
                UINotificationFeedbackGenerator(view: view).notificationOccurred(.warning)
            }
        } catch is CancellationError {
            unlockState = .unconfirmed(message: "")
        } catch let apiError as YixiaojiAPIError {
            switch apiError {
            case .notSignedIn:
                unlockState = .failed(
                    message: String(localized: "Sign in again to open lockers"),
                    isSessionExpired: true
                )
            case .missingCabinetSelection:
                unlockState = .ready
            case let .sessionExpired(message):
                let text = message.isEmpty ? String(localized: "Sign in again to open lockers") : message
                unlockState = .failed(message: text, isSessionExpired: true)
            case let .unlockUnconfirmed(message, _):
                unlockState = .unconfirmed(message: message)
                UINotificationFeedbackGenerator(view: view).notificationOccurred(.warning)
            case let .serverError(message), let .invalidCredentials(message), let .storageError(message):
                let text = message.isEmpty ? String(localized: "Check the locker and try again") : message
                unlockState = .failed(message: text, isSessionExpired: false)
            case .invalidResponse, .networkError:
                unlockState = .failed(
                    message: String(localized: "Check the locker and try again"),
                    isSessionExpired: false
                )
            }
            if case .failed = unlockState {
                UINotificationFeedbackGenerator(view: view).notificationOccurred(.error)
            }
        } catch {
            unlockState = .failed(
                message: String(localized: "Check the locker and try again"),
                isSessionExpired: false
            )
            UINotificationFeedbackGenerator(view: view).notificationOccurred(.error)
        }

        render()
    }

    func copyCode() {
        guard parcel.hasPickupCode else { return }
        dependencies.clipboard.copy(parcel.pickupCode)
        UINotificationFeedbackGenerator(view: copyButton).notificationOccurred(.success)
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: "Copied \(parcel.pickupCode)")
        )

        var config = copyButton.configuration ?? .plain()
        var titleAttr = AttributedString(String(localized: "Copied"))
        titleAttr.font = ParcelTypography.pillFont
        config.attributedTitle = titleAttr
        config.baseForegroundColor = TotePalette.inkPrimary
        copyButton.configuration = config

        copyResetTask?.cancel()
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            configureCopyButtonDefault()
        }
    }

    func openInSafari() {
        dependencies.launcher.open(AppDependencies.yixiaojiWebFallbackURL) { _ in }
    }

    func markAsPickedUp() {
        onMarkPickedUp(parcel.id)
        dismiss(animated: true)
    }

    func pushEditParcel() {
        guard unlockState != .unlocking else { return }
        let hadInFlightLookup = lookupTask != nil || isLoadingCabinets
        cancelInFlightLookup()
        if hadInFlightLookup, availableCabinets.isEmpty {
            shouldReloadLookupOnAppear = true
        }

        let editor = EditParcelViewController(
            mode: .editExisting(parcel),
            dependencies: dependencies,
            onSave: { [weak self] draft in
                self?.applyEditedDraft(draft)
            },
            onDelete: { [weak self] deleted in
                self?.handleDeletedParcel(deleted)
            }
        )
        navigationController?.pushViewController(editor, animated: true)
    }

    @discardableResult
    func applyEditedDraft(_ draft: ParsedParcelDraft) -> Bool {
        cancelInFlightLookup()
        do {
            let result = try dependencies.parcelStore.updateEditableFields(
                id: parcel.id,
                direction: draft.direction,
                channel: draft.channel,
                pickupCode: draft.pickupCode,
                trackingNumber: draft.trackingNumber,
                stationLabel: draft.stationLabel,
                note: draft.note
            )
            let updated = result.updated
            let codeOrTargetChanged = updated.normalizedPickupCode != parcel.normalizedPickupCode
                || updated.lockerMAC != parcel.lockerMAC
                || updated.lockerSiteID != parcel.lockerSiteID
            parcel = updated
            onParcelUpdated(updated)

            let isSignedIn = dependencies.yixiaoji.currentSession != nil
            guard updated.detailRoute(isSignedInToYixiaoji: isSignedIn) == .yixiaojiSmartLocker else {
                dismiss(animated: true)
                return false
            }

            selectedCabinetName = updated.stationLabel
            selectedCabinetMAC = updated.lockerMAC
            selectedSiteID = updated.lockerSiteID
            didAutoMatchCabinet = !updated.lockerMAC.isEmpty
            if codeOrTargetChanged {
                unlockState = .ready
                userSelectedCabinetManually = false
                isUsingLastSelectedCabinet = false
                isCabinetNameVerified = false
            }

            navigationController?.popViewController(animated: true)
            render()
            if codeOrTargetChanged, isSignedIn {
                startInitialLookupTask()
            }
            return true
        } catch ParcelStoreError.parcelNotFound {
            dismiss(animated: true)
            return false
        } catch {
            return false
        }
    }

    func pushLogin() {
        let existingUsername = dependencies.yixiaoji.currentSession?.username ?? ""
        let loginController = YixiaojiLoginViewController(
            dependencies: dependencies,
            initialUsername: existingUsername
        ) { [weak self] _ in
            guard let self else { return }
            unlockState = .ready
            navigationController?.popViewController(animated: true)
            render()
            startInitialLookupTask()
        }
        navigationController?.pushViewController(loginController, animated: true)
    }

    func handlePrimaryActionTapped() {
        switch unlockState {
        case .ready:
            if dependencies.yixiaoji.currentSession == nil {
                pushLogin()
            } else if canUnlock {
                startUnlockTask()
            }
        case .unlocking:
            break
        case .opened, .unconfirmed:
            markAsPickedUp()
        case .paymentRequired:
            copyCode()
        case let .failed(_, isSessionExpired):
            if isSessionExpired {
                pushLogin()
            } else if canUnlock {
                startUnlockTask()
            }
        }
    }

    func handleSecondaryActionTapped() {
        switch unlockState {
        case .opened, .unconfirmed:
            if canUnlock {
                startUnlockTask()
            }
        case .ready, .unlocking, .paymentRequired, .failed:
            openInSafari()
        }
    }
}

private extension LockerUnlockViewController {
    func handleDeletedParcel(_ deleted: Parcel) {
        cancelInFlightLookup()
        if (try? dependencies.parcelStore.delete(id: deleted.id)) != nil {
            onParcelDeleted(deleted)
        }
        dismiss(animated: true)
    }

    func startUnlockTask() {
        unlockTask?.cancel()
        unlockTask = Task { [weak self] in
            await self?.performUnlock()
        }
    }

    func findBestRemoteMatch(
        in candidates: [YixiaojiRemoteParcel],
        expectedCode: String
    ) -> YixiaojiRemoteParcel? {
        let normalizedTarget = expectedCode
        let targetIsPureDigits = Self.isASCIIPureDigits(normalizedTarget)
        let strippedTarget = String(normalizedTarget.drop(while: { $0 == "0" }))

        let matches = candidates.filter { candidate in
            let code = candidate.makeDraft().normalizedPickupCode
            let codeMatches: Bool
            if code == normalizedTarget {
                codeMatches = true
            } else if targetIsPureDigits,
                      Self.isASCIIPureDigits(code),
                      !strippedTarget.isEmpty,
                      code.count != normalizedTarget.count
            {
                let strippedCode = String(code.drop(while: { $0 == "0" }))
                codeMatches = strippedCode == strippedTarget
            } else {
                codeMatches = false
            }
            guard codeMatches,
                  !candidate.cabinetMAC.isEmpty || !candidate.siteID.isEmpty || !candidate.cabinetName.isEmpty
            else {
                return false
            }
            if ParcelStore.hasConflictingLockerTarget(
                existingMAC: selectedCabinetMAC,
                existingSiteID: selectedSiteID,
                incomingMAC: candidate.cabinetMAC,
                incomingSiteID: candidate.siteID
            ) {
                return false
            }
            return true
        }

        guard let first = matches.first else { return nil }

        let distinctTargets = Set(
            matches.compactMap { candidate -> String? in
                let mac = YixiaojiResponseParser.cleanMAC(candidate.cabinetMAC).lowercased()
                let site = YixiaojiResponseParser.cleanSiteID(candidate.siteID)
                guard !mac.isEmpty || !site.isEmpty else { return nil }
                return "\(mac)|\(site)"
            }
        )
        guard distinctTargets.count <= 1 else {
            return nil
        }
        return first
    }

    static func isASCIIPureDigits(_ value: String) -> Bool {
        !value.isEmpty && value.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    func applyMatchedRemoteParcel(
        _ remote: YixiaojiRemoteParcel,
        expectedCode: String,
        expectedLabel: String,
        expectedMAC: String,
        expectedSiteID: String
    ) {
        guard let current = try? dependencies.parcelStore.load().first(where: { $0.id == parcel.id }),
              current.isPending,
              current.channel == .locker,
              current.direction == .pickup,
              current.normalizedPickupCode == expectedCode,
              current.lockerMAC.caseInsensitiveCompare(expectedMAC) == .orderedSame,
              current.lockerSiteID == expectedSiteID,
              !ParcelStore.hasConflictingLockerTarget(
                  existingMAC: current.lockerMAC,
                  existingSiteID: current.lockerSiteID,
                  incomingMAC: remote.cabinetMAC,
                  incomingSiteID: remote.siteID
              )
        else {
            return
        }

        var updated = current
        if !remote.cabinetName.isEmpty,
           current.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
           == expectedLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        {
            updated.stationLabel = remote.cabinetName
        }
        if updated.lockerMAC.isEmpty, !remote.cabinetMAC.isEmpty {
            updated.lockerMAC = remote.cabinetMAC
        }
        if updated.lockerSiteID.isEmpty, !remote.siteID.isEmpty {
            updated.lockerSiteID = remote.siteID
        }
        if updated.trackingNumber.isEmpty, !remote.trackingNumber.isEmpty {
            updated.trackingNumber = remote.trackingNumber
        }

        isUsingLastSelectedCabinet = false
        selectedCabinetName = updated.stationLabel
        selectedCabinetMAC = updated.lockerMAC
        selectedSiteID = updated.lockerSiteID
        didAutoMatchCabinet = !updated.lockerMAC.isEmpty

        persistUpdatedParcel(updated)
    }

    func persistManualCabinetSelection(_ cabinet: YixiaojiCabinet, expectedCode: String) {
        guard let current = try? dependencies.parcelStore.load().first(where: { $0.id == parcel.id }),
              current.isPending,
              current.channel == .locker,
              current.direction == .pickup,
              current.normalizedPickupCode == expectedCode
        else {
            return
        }
        var updated = current
        updated.stationLabel = cabinet.name
        updated.lockerMAC = cabinet.mac
        updated.lockerSiteID = cabinet.id
        persistUpdatedParcel(updated)
    }

    func reconcileResolvedCabinetName(
        _ resolvedName: String,
        expectedCode: String,
        expectedLabel: String,
        expectedMAC: String,
        expectedSiteID: String
    ) {
        let cleanResolved = resolvedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanResolved.isEmpty else { return }

        guard let persisted = try? dependencies.parcelStore.load().first(where: { $0.id == parcel.id }),
              persisted.isPending,
              persisted.channel == .locker,
              persisted.direction == .pickup,
              persisted.normalizedPickupCode == expectedCode,
              persisted.lockerMAC.caseInsensitiveCompare(expectedMAC) == .orderedSame,
              persisted.lockerSiteID == expectedSiteID
        else {
            isCabinetNameVerified = false
            return
        }

        if cleanResolved == expectedLabel.trimmingCharacters(in: .whitespacesAndNewlines) {
            guard persisted.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines) == cleanResolved else {
                isCabinetNameVerified = false
                return
            }
            parcel = persisted
            isCabinetNameVerified = true
            return
        }

        guard let updated = try? dependencies.parcelStore.reconcileStationLabel(
            id: parcel.id,
            expectedStationLabel: expectedLabel,
            expectedLockerMAC: expectedMAC,
            expectedLockerSiteID: expectedSiteID,
            resolvedLabel: cleanResolved
        ) else {
            isCabinetNameVerified = false
            return
        }

        parcel = updated
        selectedCabinetName = updated.stationLabel
        isCabinetNameVerified = true
        onParcelUpdated(updated)
    }

    func persistUpdatedParcel(_ updated: Parcel) {
        parcel = updated
        if (try? dependencies.parcelStore.update(updated)) != nil {
            onParcelUpdated(updated)
        }
    }
}
