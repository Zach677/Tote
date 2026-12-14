import Core
import Foundation
import UIKit

nonisolated enum DashboardSection: Hashable {
    case shortcutsStrip
    case stationGroup(String)
    case channel(PickupChannel)
    case outbound
    case awaitingCode
    case empty
    case pickedUp
}

nonisolated enum DashboardItem: Hashable {
    case shortcutsStrip
    case parcel(Parcel.ID)
    case empty(isPending: Bool)
}

extension DashboardViewController {
    func configureDataSource() {
        let shortcutsRegistration = UICollectionView.CellRegistration<DashboardQuickLinksCell, Void> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(links: dependencies.preferences.homeQuickLinks) { [weak self] link in
                self?.openQuickLink(link)
            }
        }

        let parcelRegistration = UICollectionView.CellRegistration<ParcelListCell, Parcel.ID> { [weak self] cell, indexPath, parcelID in
            guard let self, let parcel = parcelsByID[parcelID] else { return }
            let section = dataSource.sectionIdentifier(for: indexPath.section)
            let itemsInSection = section.map { dataSource.snapshot().itemIdentifiers(inSection: $0) } ?? []
            let isLastInSection = indexPath.item >= itemsInSection.count - 1
            let isNamedStationSection = if case .stationGroup = section {
                true
            } else {
                false
            }
            let isSignedIn = dependencies.yixiaoji.currentSession != nil
            let isYixiaoji = parcel.isYixiaojiSmartLocker(isSignedInToYixiaoji: isSignedIn)

            let model = ParcelListCell.ViewModel(
                parcel: parcel,
                isNamedStationSection: isNamedStationSection,
                isYixiaojiSmartLocker: isYixiaoji,
                isLastInSection: isLastInSection,
                now: dependencies.now()
            )
            cell.configure(
                with: model,
                onUnlock: { [weak self] in
                    guard let self, let latest = parcelsByID[parcelID] else { return }
                    presentLockerUnlock(for: latest)
                },
                onPrimaryTrailingAction: { [weak self] in
                    guard let self, let latest = parcelsByID[parcelID] else { return }
                    handlePrimaryTrailingTap(for: latest, sourceView: cell)
                },
                customActions: makeAccessibilityActions(for: parcel, sourceView: cell)
            )
        }

        let emptyRegistration = UICollectionView.CellRegistration<DashboardEmptyCell, Bool> { [weak self] cell, _, isPending in
            guard let self else { return }
            cell.configure(
                isPending: isPending,
                retentionPolicy: dependencies.preferences.pickedUpRetentionPolicy
            ) { [weak self] in
                self?.presentQuickAdd()
            }
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<DashboardSectionHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            configureSectionHeader(headerView, for: section, sectionIndex: indexPath.section)
        }

        dataSource = UICollectionViewDiffableDataSource<DashboardSection, DashboardItem>(
            collectionView: collectionView
        ) { collectionView, indexPath, item in
            switch item {
            case .shortcutsStrip:
                collectionView.dequeueConfiguredReusableCell(using: shortcutsRegistration, for: indexPath, item: ())
            case let .parcel(parcelID):
                collectionView.dequeueConfiguredReusableCell(using: parcelRegistration, for: indexPath, item: parcelID)
            case let .empty(isPending):
                collectionView.dequeueConfiguredReusableCell(using: emptyRegistration, for: indexPath, item: isPending)
            }
        }

        dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath in
            if elementKind == UICollectionView.elementKindSectionHeader {
                return collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
            }
            return nil
        }
    }

    func applySnapshot(
        animatingDifferences: Bool,
        scrollToParcelID: Parcel.ID? = nil
    ) {
        let existingItems = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<DashboardSection, DashboardItem>()

        switch selectedSegment {
        case .pending:
            let quickLinks = dependencies.preferences.homeQuickLinks
            if !quickLinks.isEmpty {
                snapshot.appendSections([.shortcutsStrip])
                snapshot.appendItems([.shortcutsStrip], toSection: .shortcutsStrip)
            }

            if groups.hasPendingParcels {
                for stationGroup in groups.stationGroups {
                    let sectionID = DashboardSection.stationGroup(stationGroup.stationLabel)
                    snapshot.appendSections([sectionID])
                    snapshot.appendItems(stationGroup.parcels.map { .parcel($0.id) }, toSection: sectionID)
                }

                for section in groups.channelSections {
                    let sectionID = DashboardSection.channel(section.channel)
                    snapshot.appendSections([sectionID])
                    snapshot.appendItems(section.parcels.map { .parcel($0.id) }, toSection: sectionID)
                }

                if !groups.outbound.isEmpty {
                    snapshot.appendSections([.outbound])
                    snapshot.appendItems(groups.outbound.map { .parcel($0.id) }, toSection: .outbound)
                }

                if !groups.awaitingCode.isEmpty {
                    snapshot.appendSections([.awaitingCode])
                    snapshot.appendItems(groups.awaitingCode.map { .parcel($0.id) }, toSection: .awaitingCode)
                }
            } else {
                snapshot.appendSections([.empty])
                snapshot.appendItems([.empty(isPending: true)], toSection: .empty)
            }

        case .pickedUp:
            if groups.hasPickedUpParcels {
                snapshot.appendSections([.pickedUp])
                snapshot.appendItems(groups.pickedUp.map { .parcel($0.id) }, toSection: .pickedUp)
            } else {
                snapshot.appendSections([.empty])
                snapshot.appendItems([.empty(isPending: false)], toSection: .empty)
            }
        }

        let itemsToReconfigure = snapshot.itemIdentifiers.filter { existingItems.contains($0) }
        if !itemsToReconfigure.isEmpty {
            snapshot.reconfigureItems(itemsToReconfigure)
        }

        dataSource.apply(snapshot, animatingDifferences: animatingDifferences)
        refreshVisibleSectionHeaders()

        if let scrollToParcelID,
           let indexPath = dataSource.indexPath(for: .parcel(scrollToParcelID))
        {
            collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: animatingDifferences)
        }
    }
}

private extension DashboardViewController {
    func refreshVisibleSectionHeaders() {
        let visiblePaths = collectionView.indexPathsForVisibleSupplementaryElements(
            ofKind: UICollectionView.elementKindSectionHeader
        )
        for indexPath in visiblePaths {
            guard let headerView = collectionView.supplementaryView(
                      forElementKind: UICollectionView.elementKindSectionHeader,
                      at: indexPath
                  ) as? DashboardSectionHeaderView,
                  let section = dataSource.sectionIdentifier(for: indexPath.section)
            else { continue }

            configureSectionHeader(headerView, for: section, sectionIndex: indexPath.section)
        }
    }

    func configureSectionHeader(
        _ headerView: DashboardSectionHeaderView,
        for section: DashboardSection,
        sectionIndex: Int
    ) {
        let hasShortcuts = dataSource.snapshot().sectionIdentifiers.first == .shortcutsStrip
        let isFirstGroup = sectionIndex == (hasShortcuts ? 1 : 0)

        switch section {
        case let .stationGroup(label):
            let count = groups.stationGroups.first { $0.stationLabel == label }?.parcels.count ?? 0
            headerView.configure(title: label, count: count, isFirstSection: isFirstGroup)
        case let .channel(channel):
            let count = groups.channelSections.first { $0.channel == channel }?.parcels.count ?? 0
            headerView.configure(title: channel.localizedName, count: count, isFirstSection: isFirstGroup)
        case .outbound:
            headerView.configure(
                title: String(localized: "↗ To Send · Returns"),
                count: groups.outbound.count,
                isFirstSection: isFirstGroup
            )
        case .awaitingCode:
            headerView.configure(
                title: String(localized: "Waiting for Pickup Code"),
                count: groups.awaitingCode.count,
                isFirstSection: isFirstGroup
            )
        case .shortcutsStrip, .empty, .pickedUp:
            break
        }
    }
}

extension DashboardViewController: UICollectionViewDelegate {
    func collectionView(_: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        if case .parcel = item {
            return true
        }
        return false
    }

    func collectionView(_: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        if case .parcel = item {
            return true
        }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        let sourceView = collectionView.cellForItem(at: indexPath) ?? collectionView
        handleSelection(of: item, sourceView: sourceView)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point _: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              case let .parcel(parcelID) = dataSource.itemIdentifier(for: indexPath),
              let parcel = parcelsByID[parcelID]
        else { return nil }

        let sourceView = collectionView.cellForItem(at: indexPath) ?? collectionView
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.makeContextMenu(for: parcel, sourceView: sourceView)
        }
    }
}
