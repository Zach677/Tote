import Core
import Foundation
import UIKit

extension DashboardViewController {
    func observeExternalParcelUpdates() {
        dependencies.notificationCenter.addObserver(
            self,
            selector: #selector(handleExternalParcelsChange),
            name: .toteParcelsDidChange,
            object: nil
        )
        dependencies.notificationCenter.addObserver(
            self,
            selector: #selector(handlePreferencesChange),
            name: .totePreferencesDidChange,
            object: nil
        )
        dependencies.notificationCenter.addObserver(
            self,
            selector: #selector(handleWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        dependencies.notificationCenter.addObserver(
            self,
            selector: #selector(handleDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
    }

    @objc func handleExternalParcelsChange() {
        reloadParcels(animatingDifferences: viewIfLoaded?.window != nil)
    }

    @objc func handlePreferencesChange() {
        reloadParcels(animatingDifferences: false)
    }

    @objc func handleWillEnterForeground() {
        copyToastView.dismiss(animated: false)
        reloadParcels(animatingDifferences: false)
    }

    @objc func handleDidEnterBackground() {
        copyToastView.dismiss(animated: false)
    }

    @objc func handleSegmentChanged() {
        let segment = Segment(rawValue: segmentedControl.selectedSegmentIndex) ?? .pending
        selectSegment(segment)
    }

    func selectSegment(_ segment: Segment) {
        selectedSegment = segment
        segmentedControl.selectedSegmentIndex = segment.rawValue
        updateHeaderTitleAndCount()
        updateDockAndInsetState()
        applySnapshot(animatingDifferences: false)
        collectionView.setContentOffset(
            CGPoint(x: 0, y: -collectionView.adjustedContentInset.top),
            animated: false
        )
    }

    @objc func handleSettingsTapped() {
        presentSettings()
    }

    @objc func handleAddTapped() {
        presentQuickAdd()
    }

    @objc func handlePullToRefresh() {
        copyToastView.dismiss(animated: true)
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            await self?.syncYixiaojiIfSignedIn()
        }
    }

    @discardableResult
    func syncYixiaojiIfSignedIn() async -> AddParcelsResult? {
        defer {
            if refreshControl.isRefreshing {
                refreshControl.endRefreshing()
            }
        }

        guard dependencies.yixiaoji.currentSession != nil else {
            reloadParcels(animatingDifferences: false)
            return nil
        }

        do {
            let baselineParcels = try dependencies.parcelStore.load()
            let batch = try await dependencies.yixiaoji.fetchPendingParcels()
            let result = try dependencies.parcelStore.syncSyncedParcels(
                batch.parcels.map { $0.makeDraft() },
                markMissingSyncedLockerParcelsPickedUp: !batch.isTruncated,
                baselineParcels: baselineParcels
            )
            reloadParcels(animatingDifferences: true)
            let changedCount = result.added.count + result.updated.count + result.markedPickedUpCount
            if changedCount > 0 {
                copyToastView.showMessage(String(localized: "Updated \(changedCount) parcels"))
            } else {
                copyToastView.showMessage(String(localized: "Up to date"))
            }
            return result
        } catch is CancellationError {
            return nil
        } catch let apiError as YixiaojiAPIError {
            if case .sessionExpired = apiError {
                copyToastView.showMessage(String(localized: "Yixiaoji session expired"))
            } else if case .notSignedIn = apiError {
                copyToastView.showMessage(String(localized: "Yixiaoji session expired"))
            } else {
                presentYixiaojiSyncErrorAlert(apiError)
            }
            return nil
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Sync Yixiaoji"))
            return nil
        }
    }

    func presentSettings() {
        let settingsController = SettingsViewController(dependencies: dependencies)
        settingsController.onParcelsChanged = { [weak self] in
            self?.reloadParcels(animatingDifferences: true)
        }
        settingsController.onPreferencesChanged = { [weak self] in
            self?.reloadParcels(animatingDifferences: false)
        }
        let navigationController = UINavigationController(rootViewController: settingsController)
        TotePalette.applyPaperNavigationBar(to: navigationController.navigationBar)
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(navigationController, animated: true)
    }

    func presentLockerUnlock(for parcel: Parcel) {
        lastPresentedLockerParcel = parcel
        if let onOpenLocker {
            onOpenLocker(parcel)
            return
        }

        let unlockController = LockerUnlockViewController(parcel: parcel, dependencies: dependencies)
        unlockController.onParcelUpdated = { [weak self] _ in
            self?.reloadParcels(animatingDifferences: false)
        }
        unlockController.onParcelDeleted = { [weak self] deleted in
            self?.reloadParcels(animatingDifferences: true)
            self?.showDeleteUndoToast(for: deleted)
        }
        unlockController.onMarkPickedUp = { [weak self] parcelID in
            self?.markParcelPickedUp(id: parcelID)
        }

        let navigationController = UINavigationController(rootViewController: unlockController)
        TotePalette.applyPaperNavigationBar(to: navigationController.navigationBar)
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(navigationController, animated: true)
    }

    func presentParcelDetailSheet(for parcel: Parcel) {
        lastPresentedDetailParcel = parcel
        if let onOpenDetailSheet {
            onOpenDetailSheet(parcel)
            return
        }

        let detailController = ParcelDetailSheetViewController(parcel: parcel, dependencies: dependencies)
        detailController.onParcelUpdated = { [weak self] _ in
            self?.reloadParcels(animatingDifferences: false)
        }
        detailController.onParcelDeleted = { [weak self] deleted in
            self?.reloadParcels(animatingDifferences: true)
            self?.showDeleteUndoToast(for: deleted)
        }
        detailController.onMarkCompleted = { [weak self] parcelID in
            self?.markParcelPickedUp(id: parcelID)
        }

        let navigationController = UINavigationController(rootViewController: detailController)
        TotePalette.applyPaperNavigationBar(to: navigationController.navigationBar)
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersEdgeAttachedInCompactHeight = true
        }
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(navigationController, animated: true)
    }

    func presentEditParcel(_ parcel: Parcel) {
        let editor = EditParcelViewController(
            mode: .editExisting(parcel),
            dependencies: dependencies,
            onSave: { [weak self] updatedDraft in
                guard let self else { return }
                do {
                    let result = try dependencies.parcelStore.updateEditableFields(
                        id: parcel.id,
                        direction: updatedDraft.direction,
                        channel: updatedDraft.channel,
                        pickupCode: updatedDraft.pickupCode,
                        trackingNumber: updatedDraft.trackingNumber,
                        stationLabel: updatedDraft.stationLabel,
                        note: updatedDraft.note
                    )
                    applyLoadedParcels(result.parcels, animatingDifferences: true)
                    dismiss(animated: true)
                } catch ParcelStoreError.parcelNotFound {
                    reloadParcels(animatingDifferences: true)
                    dismiss(animated: true)
                } catch {
                    presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
                }
            },
            onDelete: { [weak self] deletedParcel in
                guard let self else { return }
                dismiss(animated: true) { [weak self] in
                    _ = self?.deleteParcel(id: deletedParcel.id)
                }
            }
        )
        let navigationController = UINavigationController(rootViewController: editor)
        TotePalette.applyPaperNavigationBar(to: navigationController.navigationBar)
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(navigationController, animated: true)
    }

    func presentQuickAdd() {
        let quickAddController = QuickAddViewController(
            dependencies: dependencies,
            existingParcels: parcels
        ) { [weak self] result in
            self?.handleQuickAddCompletion(result)
        }
        let navigationController = UINavigationController(rootViewController: quickAddController)
        TotePalette.applyPaperNavigationBar(to: navigationController.navigationBar)
        navigationController.presentationController?.delegate = quickAddController
        if let sheet = navigationController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(navigationController, animated: true)
    }

    func handleQuickAddCompletion(_ result: AddParcelsResult) {
        if selectedSegment != .pending {
            selectedSegment = .pending
            segmentedControl.selectedSegmentIndex = Segment.pending.rawValue
            updateHeaderTitleAndCount()
            updateDockAndInsetState()
        }
        reloadParcels(animatingDifferences: true, scrollToParcelID: result.firstAffectedID)
    }

    func handleSelection(of item: DashboardItem, sourceView: UIView) {
        switch item {
        case .shortcutsStrip, .empty:
            break
        case let .parcel(parcelID):
            guard let parcel = parcelsByID[parcelID] else { return }
            handleParcelTap(parcel, sourceView: sourceView)
        }
    }

    func handlePrimaryTrailingTap(for parcel: Parcel, sourceView: UIView) {
        if parcel.isPickedUp {
            _ = restoreParcel(id: parcel.id)
            return
        }
        if parcel.isTrackingOnly {
            copyTrackingNumberWithFeedback(parcel.trackingNumber, sourceView: sourceView)
            return
        }
        _ = markParcelPickedUp(id: parcel.id)
    }

    func openQuickLink(_ link: HomeQuickLink) {
        dependencies.launcher.open(link.url) { [weak self] success in
            guard let self, !success else { return }
            presentQuickLinkOpenFailureAlert(for: link)
        }
    }

    func openDuoduoLink() {
        openQuickLink(.duoduo)
    }

    func makeTrailingSwipeActions(
        for indexPath: IndexPath,
        isPickedUp: Bool
    ) -> UISwipeActionsConfiguration? {
        guard case let .parcel(parcelID) = dataSource.itemIdentifier(for: indexPath) else {
            return nil
        }
        let parcel = parcelsByID[parcelID]

        let primaryAction: UIContextualAction
        if isPickedUp {
            primaryAction = UIContextualAction(
                style: .normal,
                title: String(localized: "Restore")
            ) { [weak self] _, _, completion in
                guard let self else {
                    completion(false)
                    return
                }
                completion(restoreParcel(id: parcelID))
            }
            primaryAction.backgroundColor = TotePalette.primaryFill
            primaryAction.image = UIImage(systemName: "arrow.uturn.backward")
        } else {
            let title = parcel?.direction == .outbound
                ? String(localized: "Mark as Sent")
                : String(localized: "Mark as Picked Up")
            primaryAction = UIContextualAction(
                style: .normal,
                title: title
            ) { [weak self] _, _, completion in
                guard let self else {
                    completion(false)
                    return
                }
                completion(markParcelPickedUp(id: parcelID))
            }
            primaryAction.backgroundColor = TotePalette.primaryFill
            primaryAction.image = UIImage(systemName: "checkmark")
        }

        let deleteAction = UIContextualAction(
            style: .destructive,
            title: String(localized: "Delete")
        ) { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            completion(deleteParcel(id: parcelID))
        }
        deleteAction.backgroundColor = TotePalette.semanticDanger
        deleteAction.image = UIImage(systemName: "trash")

        // Keep the non-destructive action first so full swipe never triggers Delete.
        let configuration = UISwipeActionsConfiguration(actions: [primaryAction, deleteAction])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    func makeContextMenu(for parcel: Parcel, sourceView: UIView) -> UIMenu {
        var actions: [UIMenuElement] = []

        if parcel.isPickedUp {
            actions.append(
                UIAction(
                    title: String(localized: "Restore"),
                    image: UIImage(systemName: "arrow.uturn.backward")
                ) { [weak self] _ in
                    _ = self?.restoreParcel(id: parcel.id)
                }
            )
            actions.append(makeCopyMenuAction(for: parcel, sourceView: sourceView))
            actions.append(
                UIAction(
                    title: String(localized: "Delete"),
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { [weak self] _ in
                    _ = self?.deleteParcel(id: parcel.id)
                }
            )
            return UIMenu(children: actions)
        }

        actions.append(
            UIAction(
                title: String(localized: "Edit"),
                image: UIImage(systemName: "pencil")
            ) { [weak self] _ in
                self?.presentEditParcel(parcel)
            }
        )
        actions.append(makeCopyMenuAction(for: parcel, sourceView: sourceView))
        actions.append(makeChangeCategoryMenu(for: parcel))

        let completeTitle = parcel.direction == .outbound
            ? String(localized: "Mark as Sent")
            : String(localized: "Mark as Picked Up")
        actions.append(
            UIAction(
                title: completeTitle,
                image: UIImage(systemName: "checkmark")
            ) { [weak self] _ in
                _ = self?.markParcelPickedUp(id: parcel.id)
            }
        )
        actions.append(
            UIAction(
                title: String(localized: "Delete"),
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { [weak self] _ in
                _ = self?.deleteParcel(id: parcel.id)
            }
        )
        return UIMenu(children: actions)
    }

    func makeAccessibilityActions(for parcel: Parcel, sourceView: UIView) -> [UIAccessibilityCustomAction] {
        if parcel.isPickedUp {
            return [
                UIAccessibilityCustomAction(name: String(localized: "Restore")) { [weak self] _ in
                    self?.restoreParcel(id: parcel.id) ?? false
                },
                UIAccessibilityCustomAction(name: copyActionTitle(for: parcel)) { [weak self] _ in
                    self?.copyParcelPrimaryValue(parcel, sourceView: sourceView)
                    return true
                },
                UIAccessibilityCustomAction(name: String(localized: "Delete")) { [weak self] _ in
                    self?.deleteParcel(id: parcel.id) ?? false
                },
            ]
        }

        let completeTitle = parcel.direction == .outbound
            ? String(localized: "Mark as Sent")
            : String(localized: "Mark as Picked Up")
        return [
            UIAccessibilityCustomAction(name: completeTitle) { [weak self] _ in
                self?.markParcelPickedUp(id: parcel.id) ?? false
            },
            UIAccessibilityCustomAction(name: String(localized: "Edit")) { [weak self] _ in
                self?.presentEditParcel(parcel)
                return true
            },
            UIAccessibilityCustomAction(name: copyActionTitle(for: parcel)) { [weak self] _ in
                self?.copyParcelPrimaryValue(parcel, sourceView: sourceView)
                return true
            },
            UIAccessibilityCustomAction(name: String(localized: "Delete")) { [weak self] _ in
                self?.deleteParcel(id: parcel.id) ?? false
            },
        ]
    }

    @discardableResult
    func updateParcelCategory(
        id: Parcel.ID,
        direction: ParcelDirection,
        channel: PickupChannel
    ) -> Bool {
        guard let current = parcelsByID[id] else { return false }
        do {
            let result = try dependencies.parcelStore.updateEditableFields(
                id: id,
                direction: direction,
                channel: channel,
                pickupCode: current.pickupCode,
                trackingNumber: current.trackingNumber,
                stationLabel: current.stationLabel,
                note: current.note
            )
            applyLoadedParcels(result.parcels, animatingDifferences: true)
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    @discardableResult
    func markParcelPickedUp(id: Parcel.ID) -> Bool {
        let previousParcel = parcelsByID[id]
        do {
            let updated = try dependencies.parcelStore.markPickedUp(id: id)
            applyLoadedParcels(updated, animatingDifferences: true)

            if let previousParcel {
                let message = undoMessageForCompletion(previousParcel)
                copyToastView.showUndo(message: message) { [weak self] in
                    _ = self?.undoMarkPickedUp(id: id)
                }
            }
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    @discardableResult
    func restoreParcel(id: Parcel.ID) -> Bool {
        let previousStatus = parcelsByID[id]?.status
        do {
            let updated = try dependencies.parcelStore.restoreToPending(id: id)
            applyLoadedParcels(updated, animatingDifferences: true)

            if let previousStatus, case .pickedUp = previousStatus {
                copyToastView.showUndo(message: String(localized: "Restored to Pending")) { [weak self] in
                    _ = self?.undoRestoreToPending(id: id, previousStatus: previousStatus)
                }
            }
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    @discardableResult
    func deleteParcel(id: Parcel.ID) -> Bool {
        let deletedParcel = parcelsByID[id]
        do {
            let updated = try dependencies.parcelStore.delete(id: id)
            applyLoadedParcels(updated, animatingDifferences: true)
            if let deletedParcel {
                showDeleteUndoToast(for: deletedParcel)
            }
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    func presentStoreErrorAlert(title: String) {
        let alert = UIAlertController(
            title: title,
            message: String(localized: "Please try again."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        presentAlertIfPossible(alert)
    }
}

private extension DashboardViewController {
    func handleParcelTap(_ parcel: Parcel, sourceView: UIView) {
        if parcel.isPickedUp {
            copyParcelPrimaryValue(parcel, sourceView: sourceView)
            return
        }

        if parcel.isTrackingOnly {
            copyTrackingNumberWithFeedback(parcel.trackingNumber, sourceView: sourceView)
            return
        }

        let isSignedIn = dependencies.yixiaoji.currentSession != nil
        switch parcel.detailRoute(isSignedInToYixiaoji: isSignedIn) {
        case .yixiaojiSmartLocker:
            presentLockerUnlock(for: parcel)
        case .genericPickupCode, .genericDropoffCode:
            presentParcelDetailSheet(for: parcel)
        case .none:
            copyParcelPrimaryValue(parcel, sourceView: sourceView)
        }
    }

    func copyActionTitle(for parcel: Parcel) -> String {
        if parcel.hasPickupCode {
            return parcel.direction == .outbound
                ? String(localized: "Copy Drop-off Code")
                : String(localized: "Copy Pickup Code")
        }
        return String(localized: "Copy Tracking Number")
    }

    func makeCopyMenuAction(for parcel: Parcel, sourceView: UIView) -> UIAction {
        UIAction(
            title: copyActionTitle(for: parcel),
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            self?.copyParcelPrimaryValue(parcel, sourceView: sourceView)
        }
    }

    func makeChangeCategoryMenu(for parcel: Parcel) -> UIMenu {
        let directionActions = [
            UIAction(
                title: String(localized: "Pickup"),
                state: parcel.direction == .pickup ? .on : .off
            ) { [weak self] _ in
                _ = self?.updateParcelCategory(id: parcel.id, direction: .pickup, channel: parcel.channel)
            },
            UIAction(
                title: String(localized: "Return / Drop-off"),
                state: parcel.direction == .outbound ? .on : .off
            ) { [weak self] _ in
                _ = self?.updateParcelCategory(id: parcel.id, direction: .outbound, channel: parcel.channel)
            },
        ]

        let channelActions = PickupChannel.allCases.map { channel in
            UIAction(
                title: channel.localizedName,
                state: parcel.channel == channel ? .on : .off
            ) { [weak self] _ in
                _ = self?.updateParcelCategory(id: parcel.id, direction: parcel.direction, channel: channel)
            }
        }

        let directionGroup = UIMenu(options: .displayInline, children: directionActions)
        let channelGroup = UIMenu(options: .displayInline, children: channelActions)
        return UIMenu(
            title: String(localized: "Change Category"),
            image: UIImage(systemName: "tag"),
            children: [directionGroup, channelGroup]
        )
    }

    func copyParcelPrimaryValue(_ parcel: Parcel, sourceView: UIView) {
        if parcel.hasPickupCode {
            copyWithFeedback(parcel.pickupCode, sourceView: sourceView, showToast: true)
        } else {
            copyTrackingNumberWithFeedback(parcel.trackingNumber, sourceView: sourceView)
        }
    }

    func copyTrackingNumberWithFeedback(_ trackingNumber: String, sourceView: UIView) {
        guard !trackingNumber.isEmpty else { return }
        dependencies.clipboard.copy(trackingNumber)
        UINotificationFeedbackGenerator(view: sourceView).notificationOccurred(.success)
        let message = String(localized: "Tracking number copied")
        UIAccessibility.post(notification: .announcement, argument: message)
        copyToastView.showMessage(message)
    }

    func copyWithFeedback(
        _ value: String,
        sourceView: UIView,
        showToast: Bool,
        announce: Bool = true
    ) {
        guard !value.isEmpty else { return }
        dependencies.clipboard.copy(value)
        UINotificationFeedbackGenerator(view: sourceView).notificationOccurred(.success)
        if announce {
            UIAccessibility.post(
                notification: .announcement,
                argument: String(localized: "Copied \(value)")
            )
        }
        if showToast {
            copyToastView.show(copiedValue: value)
        }
    }

    func undoMessageForCompletion(_ parcel: Parcel) -> String {
        if parcel.direction == .outbound {
            if let tail = PickupCodeDisplayFormatter.shortTail(for: parcel) {
                return String(localized: "Sent \(tail)")
            }
            return String(localized: "Marked as sent")
        }
        if let tail = PickupCodeDisplayFormatter.shortTail(for: parcel) {
            return String(localized: "Picked up \(tail)")
        }
        return String(localized: "Picked up 1 parcel")
    }

    func showDeleteUndoToast(for parcel: Parcel) {
        let message = if let tail = PickupCodeDisplayFormatter.shortTail(for: parcel) {
            String(localized: "Deleted \(tail)")
        } else {
            String(localized: "Deleted 1 parcel")
        }
        copyToastView.showUndo(message: message) { [weak self] in
            _ = self?.undoDeleteParcel(parcel)
        }
    }

    @discardableResult
    func undoMarkPickedUp(id: Parcel.ID) -> Bool {
        do {
            let updated = try dependencies.parcelStore.restoreToPending(id: id)
            applyLoadedParcels(updated, animatingDifferences: true)
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    @discardableResult
    func undoRestoreToPending(id: Parcel.ID, previousStatus: ParcelStatus) -> Bool {
        do {
            let updated = try dependencies.parcelStore.restoreStatus(id: id, status: previousStatus)
            applyLoadedParcels(updated, animatingDifferences: true)
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    @discardableResult
    func undoDeleteParcel(_ parcel: Parcel) -> Bool {
        do {
            let updated = try dependencies.parcelStore.restoreDeleted(parcel)
            applyLoadedParcels(updated, animatingDifferences: true)
            return true
        } catch {
            presentStoreErrorAlert(title: String(localized: "Couldn’t Save Parcels"))
            return false
        }
    }

    func presentQuickLinkOpenFailureAlert(for link: HomeQuickLink) {
        let alert = UIAlertController(
            title: link.unavailableAlertTitle,
            message: link.unavailableAlertMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        presentAlertIfPossible(alert)
    }

    func presentYixiaojiSyncErrorAlert(_ error: YixiaojiAPIError) {
        let title: String
        let message: String
        let showSettings: Bool

        switch error {
        case .sessionExpired, .notSignedIn:
            title = String(localized: "Session Expired")
            message = String(localized: "Your Yixiaoji session expired. Please sign in again in Settings.")
            showSettings = true
        case let .serverError(serverMessage), let .invalidCredentials(serverMessage), let .storageError(serverMessage):
            title = String(localized: "Couldn’t Sync Yixiaoji")
            message = serverMessage.isEmpty ? String(localized: "Please try again.") : serverMessage
            showSettings = false
        case .missingCabinetSelection, .unlockUnconfirmed, .invalidResponse, .networkError:
            title = String(localized: "Couldn’t Sync Yixiaoji")
            message = String(localized: "Check your connection, then try again.")
            showSettings = false
        }

        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        if showSettings {
            alert.addAction(
                UIAlertAction(title: String(localized: "Settings"), style: .default) { [weak self] _ in
                    self?.presentSettings()
                }
            )
        }
        let okAction = UIAlertAction(title: String(localized: "OK"), style: .default)
        alert.addAction(okAction)
        alert.preferredAction = okAction
        presentAlertIfPossible(alert)
    }

    func presentAlertIfPossible(_ alert: UIAlertController) {
        guard presentedViewController == nil, viewIfLoaded?.window != nil else { return }
        present(alert, animated: true)
    }
}
