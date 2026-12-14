import UIKit

nonisolated enum HomeQuickLinksSection: Hashable {
    case links
}

final class HomeQuickLinksViewController: UIViewController {
    let dependencies: AppDependencies
    var onChanged: () -> Void = {}

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<HomeQuickLinksSection, HomeQuickLink>!

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Home Quick Links")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = TotePalette.paper

        let layout = UICollectionViewCompositionalLayout { _, layoutEnvironment in
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = TotePalette.paper
            config.showsSeparators = false
            config.footerMode = .supplementary
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = TotePalette.paper
        collectionView.delegate = self
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let cellRegistration = UICollectionView.CellRegistration<SettingsHairlineRowCell, HomeQuickLink> { [weak self] cell, indexPath, link in
            guard let self else { return }
            let isSelected = dependencies.preferences.homeQuickLinks.contains(link)
            let isLast = indexPath.item >= HomeQuickLink.allCases.count - 1
            cell.configure(
                title: link.localizedTitle,
                accessory: .checkmark(isSelected),
                isLast: isLast
            )
        }

        let footerRegistration = UICollectionView.SupplementaryRegistration<SettingsGroupFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { footerView, _, _ in
            footerView.configure(text: String(localized: "Shown at the top of Pending when enabled."))
        }

        dataSource = UICollectionViewDiffableDataSource<HomeQuickLinksSection, HomeQuickLink>(
            collectionView: collectionView
        ) { collectionView, indexPath, link in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: link)
        }
        dataSource.supplementaryViewProvider = { collectionView, elementKind, indexPath in
            guard elementKind == UICollectionView.elementKindSectionFooter else { return nil }
            return collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
        }

        applySnapshot()
    }

    func toggle(_ link: HomeQuickLink) {
        var current = dependencies.preferences.homeQuickLinks
        if let idx = current.firstIndex(of: link) {
            current.remove(at: idx)
        } else {
            current.append(link)
        }
        dependencies.preferences.homeQuickLinks = current
        dependencies.notificationCenter.post(name: .totePreferencesDidChange, object: nil)
        applySnapshot()
        onChanged()
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<HomeQuickLinksSection, HomeQuickLink>()
        snapshot.appendSections([.links])
        snapshot.appendItems(HomeQuickLink.allCases, toSection: .links)
        if !dataSource.snapshot().itemIdentifiers.isEmpty {
            snapshot.reconfigureItems(HomeQuickLink.allCases)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}

extension HomeQuickLinksViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let link = dataSource.itemIdentifier(for: indexPath) else { return }
        toggle(link)
    }
}
