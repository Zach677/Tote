import Core
import UIKit

extension LockerUnlockViewController {
    func configureNavigationBar() {
        title = String(localized: "Smart Locker")
        navigationItem.largeTitleDisplayMode = .never
        TotePalette.applyPaperNavigationBar(to: navigationController?.navigationBar)

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Close"),
            primaryAction: UIAction { [weak self] _ in
                guard let self, unlockState != .unlocking else { return }
                dismiss(animated: true)
            }
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Edit"),
            primaryAction: UIAction { [weak self] _ in
                self?.pushEditParcel()
            }
        )
    }

    func configureLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.backgroundColor = TotePalette.paper
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 14
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        configureCodeSection()
        configureCabinetBar()
        configureStageView()
        configureActionButtons()

        contentStack.addArrangedSubview(codeSectionView)
        contentStack.addArrangedSubview(cabinetBar)
        contentStack.addArrangedSubview(stageView)
        contentStack.addArrangedSubview(primaryButton)
        contentStack.addArrangedSubview(secondaryButton)
        contentStack.setCustomSpacing(8, after: primaryButton)

        registerForTraitChanges([
            UITraitUserInterfaceStyle.self,
            UITraitAccessibilityContrast.self,
            UITraitPreferredContentSizeCategory.self,
        ]) { (controller: Self, _) in
            controller.updateBorderColors()
            controller.updateAdaptiveCodeRow()
        }
        updateBorderColors()
        updateAdaptiveCodeRow()
    }

    func configureCopyButtonDefault() {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkPrimary
        var titleAttr = AttributedString(String(localized: "Copy"))
        titleAttr.font = ParcelTypography.pillFont
        config.attributedTitle = titleAttr
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        copyButton.configuration = config
        copyButton.backgroundColor = .clear
        copyButton.layer.cornerRadius = 15
        copyButton.layer.cornerCurve = .continuous
        copyButton.layer.borderWidth = 0.5
        copyButton.layer.borderColor = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
    }

    func updateBorderColors() {
        let color = TotePalette.hairlineStrong.resolvedColor(with: traitCollection).cgColor
        copyButton.layer.borderColor = color
        cabinetPickerButton.layer.borderColor = color
    }

    func updateAdaptiveCodeRow() {
        let isAX = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        codeRowStack.axis = isAX ? .vertical : .horizontal
        codeRowStack.alignment = isAX ? .leading : .center
        codeRowStack.spacing = isAX ? 10 : 12
    }
}

private extension LockerUnlockViewController {
    func configureCodeSection() {
        codeEyebrowLabel.font = ParcelTypography.rowMetaFont
        codeEyebrowLabel.textColor = TotePalette.inkSecondary
        codeEyebrowLabel.adjustsFontForContentSizeCategory = true
        codeEyebrowLabel.numberOfLines = 1

        codeLabel.numberOfLines = 0
        codeLabel.lineBreakMode = .byCharWrapping
        codeLabel.adjustsFontForContentSizeCategory = true

        configureCopyButtonDefault()
        copyButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
        copyButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyButton.addAction(
            UIAction { [weak self] _ in
                self?.copyCode()
            },
            for: .touchUpInside
        )

        codeRowStack.axis = .horizontal
        codeRowStack.alignment = .center
        codeRowStack.spacing = 12
        codeRowStack.addArrangedSubview(codeLabel)
        codeRowStack.addArrangedSubview(copyButton)

        codeMetaLabel.font = ParcelTypography.rowMetaFont
        codeMetaLabel.textColor = TotePalette.inkSecondary
        codeMetaLabel.adjustsFontForContentSizeCategory = true
        codeMetaLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [codeEyebrowLabel, codeRowStack, codeMetaLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 6

        codeSectionView.addSubview(stack)
        codeSectionView.addSubview(codeHairline)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: codeSectionView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: codeSectionView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: codeSectionView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: codeHairline.topAnchor, constant: -14),

            codeHairline.leadingAnchor.constraint(equalTo: codeSectionView.leadingAnchor),
            codeHairline.trailingAnchor.constraint(equalTo: codeSectionView.trailingAnchor),
            codeHairline.bottomAnchor.constraint(equalTo: codeSectionView.bottomAnchor),
        ])
    }

    func configureCabinetBar() {
        cabinetBar.backgroundColor = TotePalette.surfaceSubtle
        cabinetBar.layer.cornerRadius = 14
        cabinetBar.layer.cornerCurve = .continuous

        cabinetValueLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14.5, weight: .semibold),
            maximumPointSize: 22
        )
        cabinetValueLabel.textColor = TotePalette.inkPrimary
        cabinetValueLabel.adjustsFontForContentSizeCategory = true
        cabinetValueLabel.numberOfLines = 2

        cabinetStatusLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 12.5, weight: .regular),
            maximumPointSize: 18
        )
        cabinetStatusLabel.textColor = TotePalette.inkSecondary
        cabinetStatusLabel.adjustsFontForContentSizeCategory = true
        cabinetStatusLabel.numberOfLines = 0

        cabinetPickerButton.showsMenuAsPrimaryAction = true
        cabinetPickerButton.backgroundColor = .clear
        cabinetPickerButton.layer.cornerRadius = 14
        cabinetPickerButton.layer.cornerCurve = .continuous
        cabinetPickerButton.layer.borderWidth = 0.5
        cabinetPickerButton.setContentHuggingPriority(.required, for: .horizontal)
        cabinetPickerButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let leftStack = UIStackView(arrangedSubviews: [cabinetValueLabel, cabinetStatusLabel])
        leftStack.axis = .vertical
        leftStack.spacing = 3

        let rowStack = UIStackView(arrangedSubviews: [leftStack, cabinetPickerButton])
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12

        cabinetBar.addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.topAnchor.constraint(equalTo: cabinetBar.topAnchor, constant: 12),
            rowStack.bottomAnchor.constraint(equalTo: cabinetBar.bottomAnchor, constant: -12),
            rowStack.leadingAnchor.constraint(equalTo: cabinetBar.leadingAnchor, constant: 14),
            rowStack.trailingAnchor.constraint(equalTo: cabinetBar.trailingAnchor, constant: -14),
        ])
    }

    func configureStageView() {
        stageView.isHidden = true

        stageDotView.translatesAutoresizingMaskIntoConstraints = false
        stageDotView.layer.cornerRadius = 3
        NSLayoutConstraint.activate([
            stageDotView.widthAnchor.constraint(equalToConstant: 6),
            stageDotView.heightAnchor.constraint(equalToConstant: 6),
        ])

        stageTitleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .medium),
            maximumPointSize: 22
        )
        stageTitleLabel.adjustsFontForContentSizeCategory = true
        stageTitleLabel.numberOfLines = 0

        stageStatusStack.axis = .horizontal
        stageStatusStack.alignment = .center
        stageStatusStack.spacing = 7
        stageStatusStack.addArrangedSubview(stageDotView)
        stageStatusStack.addArrangedSubview(stageTitleLabel)

        stageHeroLabel.font = ParcelTypography.compartmentHeroFont
        stageHeroLabel.textColor = TotePalette.inkPrimary
        stageHeroLabel.textAlignment = .center
        stageHeroLabel.adjustsFontForContentSizeCategory = true
        stageHeroLabel.numberOfLines = 0

        stageMessageLabel.font = ParcelTypography.rowMetaFont
        stageMessageLabel.textColor = TotePalette.inkSecondary
        stageMessageLabel.textAlignment = .center
        stageMessageLabel.adjustsFontForContentSizeCategory = true
        stageMessageLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [stageStatusStack, stageHeroLabel, stageMessageLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8

        stageView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: stageView.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: stageView.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: stageView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: stageView.trailingAnchor, constant: -12),
        ])
    }

    func configureActionButtons() {
        primaryButton.translatesAutoresizingMaskIntoConstraints = false
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        primaryButton.addAction(
            UIAction { [weak self] _ in
                self?.handlePrimaryActionTapped()
            },
            for: .touchUpInside
        )

        secondaryButton.translatesAutoresizingMaskIntoConstraints = false
        secondaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        secondaryButton.addAction(
            UIAction { [weak self] _ in
                self?.handleSecondaryActionTapped()
            },
            for: .touchUpInside
        )
    }
}
