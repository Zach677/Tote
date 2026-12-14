import Core
import UIKit

extension DashboardViewController {
    func configureNavigationBar() {
        TotePalette.applyPaperNavigationBar(to: navigationController?.navigationBar, showScrollHairline: false)
        navigationItem.largeTitleDisplayMode = .never

        headerTitleLabel.font = ParcelTypography.dashboardTitleFont
        headerTitleLabel.textColor = TotePalette.inkPrimary
        headerTitleLabel.adjustsFontForContentSizeCategory = true

        headerCountLabel.font = ParcelTypography.dashboardCountFont
        headerCountLabel.textColor = TotePalette.inkMuted
        headerCountLabel.adjustsFontForContentSizeCategory = true

        titleCountView.axis = .horizontal
        titleCountView.alignment = .firstBaseline
        titleCountView.spacing = 7
        titleCountView.addArrangedSubview(headerTitleLabel)
        titleCountView.addArrangedSubview(headerCountLabel)
        let leftItem = UIBarButtonItem(customView: titleCountView)
        leftItem.hidesSharedBackground = true
        navigationItem.leftBarButtonItem = leftItem

        segmentedControl.selectedSegmentIndex = selectedSegment.rawValue
        segmentedControl.apportionsSegmentWidthsByContent = true
        segmentedControl.backgroundColor = TotePalette.surfaceSubtle
        segmentedControl.selectedSegmentTintColor = TotePalette.paper
        let segmentFont = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .medium),
            maximumPointSize: 16
        )
        segmentedControl.setTitleTextAttributes(
            [.foregroundColor: TotePalette.inkSecondary, .font: segmentFont],
            for: .normal
        )
        segmentedControl.setTitleTextAttributes(
            [.foregroundColor: TotePalette.inkPrimary, .font: segmentFont],
            for: .selected
        )
        segmentedControl.addTarget(self, action: #selector(handleSegmentChanged), for: .valueChanged)

        let gearConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        let settingsButton = UIButton(type: .system)
        settingsButton.setImage(UIImage(systemName: "gearshape", withConfiguration: gearConfig), for: .normal)
        settingsButton.tintColor = TotePalette.inkSecondary
        settingsButton.accessibilityLabel = String(localized: "Settings")
        settingsButton.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        settingsButton.addAction(
            UIAction { [weak self] _ in
                self?.handleSettingsTapped()
            },
            for: .touchUpInside
        )
        settingsBarButtonItem = UIBarButtonItem(customView: settingsButton)
        settingsBarButtonItem.hidesSharedBackground = true
        segmentBarButtonItem = UIBarButtonItem(customView: segmentedControl)
        segmentBarButtonItem.hidesSharedBackground = true

        navigationItem.rightBarButtonItems = [settingsBarButtonItem, segmentBarButtonItem]

        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
        ]) { (controller: Self, _) in
            controller.updateAdaptiveNavigationLayout()
            controller.updateDockAppearance()
        }
    }

    func updateHeaderTitleAndCount() {
        let title: String
        let count: Int
        switch selectedSegment {
        case .pending:
            title = String(localized: "Pending")
            count = groups.pendingCount
        case .pickedUp:
            title = String(localized: "Picked Up")
            count = groups.pickedUp.count
        }
        headerTitleLabel.attributedText = NSAttributedString(
            string: title,
            attributes: [
                .font: ParcelTypography.dashboardTitleFont,
                .foregroundColor: TotePalette.inkPrimary,
                .kern: -0.5,
            ]
        )
        headerCountLabel.text = "\(count)"
        headerCountLabel.isHidden = count == 0
    }

    func updateAdaptiveNavigationLayout() {
        let availableWidth = view.bounds.width
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: ParcelTypography.dashboardTitleFont,
            .kern: -0.5,
        ]
        let pendingTitleWidth = (String(localized: "Pending") as NSString).size(withAttributes: titleAttrs).width
        let pickedUpTitleWidth = (String(localized: "Picked Up") as NSString).size(withAttributes: titleAttrs).width
        let countWidth = ("99" as NSString).size(withAttributes: [.font: ParcelTypography.dashboardCountFont]).width
        let worstCaseLeftWidth = max(pendingTitleWidth, pickedUpTitleWidth) + 7 + countWidth
        let segmentWidth = max(segmentedControl.intrinsicContentSize.width, 110)
        let estimatedNavWidth = worstCaseLeftWidth + segmentWidth + 44 + 72

        let shouldMoveInline = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            || (availableWidth > 0 && (availableWidth < 360 || estimatedNavWidth > availableWidth))

        guard shouldMoveInline != isUsingInlineSegment || inlineSegmentContainer.superview == nil else {
            return
        }
        isUsingInlineSegment = shouldMoveInline

        if shouldMoveInline {
            navigationItem.rightBarButtonItems = [settingsBarButtonItem]
            segmentedControl.removeFromSuperview()
            segmentedControl.apportionsSegmentWidthsByContent = false
            segmentedControl.translatesAutoresizingMaskIntoConstraints = false
            inlineSegmentContainer.addSubview(segmentedControl)
            NSLayoutConstraint.activate([
                segmentedControl.topAnchor.constraint(equalTo: inlineSegmentContainer.topAnchor, constant: 6),
                segmentedControl.bottomAnchor.constraint(equalTo: inlineSegmentContainer.bottomAnchor, constant: -8),
                segmentedControl.leadingAnchor.constraint(equalTo: inlineSegmentContainer.leadingAnchor, constant: 20),
                segmentedControl.trailingAnchor.constraint(equalTo: inlineSegmentContainer.trailingAnchor, constant: -20),
                segmentedControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            ])
            inlineSegmentHeightConstraint?.isActive = false
            inlineSegmentContainer.isHidden = false
        } else {
            inlineSegmentContainer.isHidden = true
            inlineSegmentHeightConstraint?.isActive = true
            segmentedControl.removeFromSuperview()
            segmentedControl.apportionsSegmentWidthsByContent = true
            segmentedControl.translatesAutoresizingMaskIntoConstraints = true
            segmentedControl.sizeToFit()
            segmentedControl.frame.size.height = 30
            segmentBarButtonItem = UIBarButtonItem(customView: segmentedControl)
            segmentBarButtonItem.hidesSharedBackground = true
            navigationItem.rightBarButtonItems = [settingsBarButtonItem, segmentBarButtonItem]
        }
    }

    func configureCollectionView() {
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeCollectionViewLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = TotePalette.paper
        collectionView.delegate = self
        refreshControl.tintColor = TotePalette.inkSecondary
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        setCollectionView(collectionView)
    }

    func configureFloatingDock() {
        floatingDock.translatesAutoresizingMaskIntoConstraints = false

        pastePhotoGlassView.translatesAutoresizingMaskIntoConstraints = false
        pastePhotoGlassView.clipsToBounds = true
        pastePhotoGlassView.layer.cornerRadius = 22
        pastePhotoGlassView.layer.cornerCurve = .continuous
        pastePhotoGlassView.layer.borderWidth = 0.5
        pastePhotoGlassView.layer.shadowColor = UIColor.black.cgColor
        pastePhotoGlassView.layer.shadowOpacity = 0.08
        pastePhotoGlassView.layer.shadowRadius = 12
        pastePhotoGlassView.layer.shadowOffset = CGSize(width: 0, height: 6)

        pastePhotoPillButton.translatesAutoresizingMaskIntoConstraints = false
        pastePhotoPillButton.addAction(
            UIAction { [weak self] _ in
                self?.handleAddTapped()
            },
            for: .touchUpInside
        )
        pastePhotoGlassView.contentView.addSubview(pastePhotoPillButton)

        NSLayoutConstraint.activate([
            pastePhotoPillButton.topAnchor.constraint(equalTo: pastePhotoGlassView.contentView.topAnchor),
            pastePhotoPillButton.bottomAnchor.constraint(equalTo: pastePhotoGlassView.contentView.bottomAnchor),
            pastePhotoPillButton.leadingAnchor.constraint(equalTo: pastePhotoGlassView.contentView.leadingAnchor),
            pastePhotoPillButton.trailingAnchor.constraint(equalTo: pastePhotoGlassView.contentView.trailingAnchor),
            pastePhotoGlassView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])

        var addConfig = UIButton.Configuration.filled()
        addConfig.baseBackgroundColor = TotePalette.primaryFill
        addConfig.baseForegroundColor = TotePalette.primaryForeground
        addConfig.cornerStyle = .capsule
        addConfig.image = UIImage(
            systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        )
        addFloatingButton.configuration = addConfig
        addFloatingButton.translatesAutoresizingMaskIntoConstraints = false
        addFloatingButton.accessibilityLabel = String(localized: "Add Parcel")
        addFloatingButton.layer.shadowColor = UIColor.black.cgColor
        addFloatingButton.layer.shadowOpacity = 0.18
        addFloatingButton.layer.shadowRadius = 14
        addFloatingButton.layer.shadowOffset = CGSize(width: 0, height: 6)
        addFloatingButton.addAction(
            UIAction { [weak self] _ in
                self?.handleAddTapped()
            },
            for: .touchUpInside
        )

        floatingDock.addSubview(pastePhotoGlassView)
        floatingDock.addSubview(addFloatingButton)

        NSLayoutConstraint.activate([
            pastePhotoGlassView.leadingAnchor.constraint(equalTo: floatingDock.leadingAnchor),
            pastePhotoGlassView.centerYAnchor.constraint(equalTo: addFloatingButton.centerYAnchor),
            pastePhotoGlassView.trailingAnchor.constraint(lessThanOrEqualTo: addFloatingButton.leadingAnchor, constant: -12),

            addFloatingButton.topAnchor.constraint(equalTo: floatingDock.topAnchor),
            addFloatingButton.bottomAnchor.constraint(equalTo: floatingDock.bottomAnchor),
            addFloatingButton.trailingAnchor.constraint(equalTo: floatingDock.trailingAnchor),
            addFloatingButton.widthAnchor.constraint(equalToConstant: 48),
            addFloatingButton.heightAnchor.constraint(equalToConstant: 48),
        ])

        updateDockPillTitleForWidth()
        updateDockAppearance()
    }

    func updateDockPillTitleForWidth() {
        let isNarrow = view.bounds.width > 0 && view.bounds.width < 380
        let title = isNarrow
            ? String(localized: "Paste · Photo")
            : String(localized: "Paste / Photo")

        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkPrimary
        config.image = UIImage(
            systemName: "doc.on.clipboard",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        )
        config.imagePadding = 7
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        var attr = AttributedString(title)
        attr.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 13, weight: .medium),
            maximumPointSize: 17
        )
        config.attributedTitle = attr
        pastePhotoPillButton.configuration = config
    }

    func updateDockAppearance() {
        pastePhotoGlassView.layer.borderColor = TotePalette.hairline.resolvedColor(with: traitCollection).cgColor
    }

    func updateDockAndInsetState() {
        let showDock = selectedSegment == .pending
        floatingDock.isHidden = !showDock

        let bottomInset: CGFloat = showDock ? 96 : 32
        let indicatorInset: CGFloat = showDock ? 76 : 16
        collectionView.contentInset.bottom = bottomInset
        collectionView.verticalScrollIndicatorInsets.bottom = indicatorInset

        toastBottomToDockConstraint.isActive = showDock
        toastBottomToSafeAreaConstraint.isActive = !showDock
    }

    func configureHierarchy() {
        inlineSegmentContainer.translatesAutoresizingMaskIntoConstraints = false
        inlineSegmentContainer.backgroundColor = TotePalette.paper
        inlineSegmentContainer.isHidden = true
        inlineSegmentHeightConstraint = inlineSegmentContainer.heightAnchor.constraint(equalToConstant: 0)
        inlineSegmentHeightConstraint.isActive = true

        copyToastView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(inlineSegmentContainer)
        view.addSubview(collectionView)
        view.addSubview(floatingDock)
        view.addSubview(copyToastView)

        toastBottomToDockConstraint = copyToastView.bottomAnchor.constraint(
            equalTo: floatingDock.topAnchor,
            constant: -12
        )
        toastBottomToSafeAreaConstraint = copyToastView.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: -16
        )

        NSLayoutConstraint.activate([
            inlineSegmentContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            inlineSegmentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            inlineSegmentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            collectionView.topAnchor.constraint(equalTo: inlineSegmentContainer.bottomAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            floatingDock.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            floatingDock.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            floatingDock.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),

            copyToastView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            copyToastView.leadingAnchor.constraint(
                greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor,
                constant: 20
            ),
            copyToastView.trailingAnchor.constraint(
                lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor,
                constant: -20
            ),
        ])
    }

    func makeCollectionViewLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, layoutEnvironment in
            let sectionIdentifier = self?.dataSource?.sectionIdentifier(for: sectionIndex)
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = TotePalette.paper
            config.showsSeparators = false

            switch sectionIdentifier {
            case .stationGroup, .channel, .outbound, .awaitingCode:
                config.headerMode = .supplementary
                config.footerMode = .none
                config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                    self?.makeTrailingSwipeActions(for: indexPath, isPickedUp: false)
                }
            case .pickedUp:
                config.headerMode = .none
                config.footerMode = .none
                config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                    self?.makeTrailingSwipeActions(for: indexPath, isPickedUp: true)
                }
            case .shortcutsStrip, .empty, .none:
                config.headerMode = .none
                config.footerMode = .none
            }

            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: layoutEnvironment)
        }
    }
}
