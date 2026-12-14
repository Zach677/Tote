import Core
import UIKit

extension LockerUnlockViewController {
    func render() {
        let isUnlocking = unlockState == .unlocking
        isModalInPresentation = isUnlocking
        navigationController?.isModalInPresentation = isUnlocking
        navigationItem.leftBarButtonItem?.isEnabled = !isUnlocking
        navigationItem.rightBarButtonItem?.isEnabled = !isUnlocking

        renderCodeSection()
        renderCabinetBar()
        renderStateAndButtons()
        updateSheetDetentsIfNeeded()
    }
}

private extension LockerUnlockViewController {
    func renderCodeSection() {
        codeEyebrowLabel.text = nil
        codeEyebrowLabel.isHidden = true

        codeLabel.attributedText = ParcelTypography.attributedOpticalCode(
            parcel.pickupCode,
            isTrackingOnly: false,
            style: .sheetSmartLocker
        )
        codeLabel.accessibilityLabel = parcel.pickupCode

        let meta = buildLockerCodeMeta()
        codeMetaLabel.attributedText = meta.attributed
        codeMetaLabel.isHidden = meta.plain.isEmpty
    }

    func buildLockerCodeMeta() -> (attributed: NSAttributedString, plain: String) {
        let baseFont = ParcelTypography.rowMetaFont
        let baseColor = TotePalette.inkSecondary
        let now = dependencies.now()
        let note = parcel.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let elapsed = now.timeIntervalSince(parcel.createdAt)

        if elapsed > 24 * 3600 {
            let hours = Int(floor(elapsed / 3600))
            let overdueText = if hours >= 48 {
                String(localized: "Stored \(hours / 24) days")
            } else {
                String(localized: "Stored \(hours) hr")
            }
            let result = NSMutableAttributedString()
            if !note.isEmpty {
                result.append(
                    NSAttributedString(
                        string: "\(note) · ",
                        attributes: [.font: baseFont, .foregroundColor: baseColor]
                    )
                )
            }
            result.append(ParcelListCell.warningDotAttachment(font: baseFont))
            result.append(
                NSAttributedString(
                    string: " \(overdueText)",
                    attributes: [
                        .font: ParcelTypography.rowMetaMediumFont,
                        .foregroundColor: TotePalette.semanticWarning,
                    ]
                )
            )
            let plain = note.isEmpty ? overdueText : "\(note) · \(overdueText)"
            return (result, plain)
        }

        let time = ParcelListCell.formattedArrivalTime(parcel.createdAt, relativeTo: now)
        let text = [note, time].filter { !$0.isEmpty }.joined(separator: " · ")
        return (
            NSAttributedString(string: text, attributes: [.font: baseFont, .foregroundColor: baseColor]),
            text
        )
    }

    func renderCabinetBar() {
        let isSignedIn = dependencies.yixiaoji.currentSession != nil

        if !isSignedIn {
            cabinetValueLabel.text = selectedCabinetName.isEmpty
                ? String(localized: "Yixiaoji Not Signed In")
                : selectedCabinetName
            cabinetStatusLabel.text = String(localized: "Sign in to open lockers directly")
            cabinetPickerButton.isHidden = true
            return
        }

        if hasExplicitCabinetTarget {
            cabinetValueLabel.text = selectedCabinetName.isEmpty
                ? String(localized: "Locker")
                : selectedCabinetName
        } else {
            cabinetValueLabel.text = selectedCabinetName.isEmpty
                ? String(localized: "No Locker Selected")
                : selectedCabinetName
        }

        if didAutoMatchCabinet, !selectedCabinetMAC.isEmpty, isCabinetNameVerified {
            cabinetStatusLabel.text = String(localized: "Matched to this locker")
        } else if isUsingLastSelectedCabinet, hasExplicitCabinetTarget {
            cabinetStatusLabel.text = String(localized: "Last used — check before opening")
        } else if hasExplicitCabinetTarget {
            cabinetStatusLabel.text = String(localized: "Check the locker in front of you")
        } else {
            cabinetStatusLabel.text = String(localized: "Choose the locker in front of you")
        }

        if !availableCabinets.isEmpty {
            let buttonTitle = hasExplicitCabinetTarget
                ? String(localized: "Change")
                : String(localized: "Select")
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = TotePalette.inkPrimary
            var attr = AttributedString(buttonTitle)
            attr.font = ParcelTypography.pillFont
            config.attributedTitle = attr
            config.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
            cabinetPickerButton.configuration = config
            cabinetPickerButton.menu = makeCabinetMenu()
            cabinetPickerButton.isHidden = false
            cabinetPickerButton.isEnabled = unlockState != .unlocking
        } else {
            cabinetPickerButton.isHidden = true
        }
    }

    func makeCabinetMenu() -> UIMenu {
        let matchedCabinet = YixiaojiCabinetResolver.resolve(
            mac: selectedCabinetMAC,
            siteID: selectedSiteID,
            in: availableCabinets
        )
        let actions = availableCabinets.map { cabinet in
            let isSelected = matchedCabinet == cabinet
            return UIAction(
                title: cabinet.name,
                subtitle: cabinet.displayDetail.isEmpty ? nil : cabinet.displayDetail,
                state: isSelected ? .on : .off
            ) { [weak self] _ in
                self?.selectCabinet(cabinet)
            }
        }
        return UIMenu(title: String(localized: "Choose Locker"), options: .singleSelection, children: actions)
    }

    func renderStateAndButtons() {
        let isSignedIn = dependencies.yixiaoji.currentSession != nil

        switch unlockState {
        case .ready:
            if !isSignedIn {
                if selectedCabinetName.isEmpty {
                    stageView.isHidden = true
                } else {
                    configureStage(
                        dotColor: TotePalette.inkMuted,
                        title: String(localized: "Yixiaoji Not Signed In"),
                        titleColor: TotePalette.inkSecondary,
                        hero: nil,
                        message: nil
                    )
                }
                applyPrimaryButton(
                    title: String(localized: "Sign In to Yixiaoji"),
                    isLoading: false,
                    isEnabled: true
                )
            } else if isLoadingCabinets {
                stageView.isHidden = true
                applyPrimaryButton(
                    title: String(localized: "Loading Lockers…"),
                    isLoading: true,
                    isEnabled: false
                )
            } else if !hasExplicitCabinetTarget {
                configureStage(
                    dotColor: TotePalette.inkMuted,
                    title: String(localized: "No Locker Selected"),
                    titleColor: TotePalette.inkSecondary,
                    hero: nil,
                    message: String(localized: "Choose the locker in front of you")
                )
                applyPrimaryButton(
                    title: String(localized: "Choose Locker"),
                    isLoading: false,
                    isEnabled: false
                )
            } else {
                stageView.isHidden = true
                applyPrimaryButton(
                    title: String(localized: "Open Locker"),
                    isLoading: false,
                    isEnabled: true
                )
            }
            applySecondaryButton(title: String(localized: "Open Yixiaoji on Web"), isEnabled: true)

        case .unlocking:
            configureStage(
                dotColor: nil,
                title: String(localized: "Opening Locker…"),
                titleColor: TotePalette.inkSecondary,
                hero: nil,
                message: selectedCabinetName.isEmpty ? nil : selectedCabinetName
            )
            applyPrimaryButton(
                title: String(localized: "Opening Locker…"),
                isLoading: true,
                isEnabled: false
            )
            applySecondaryButton(title: String(localized: "Open Yixiaoji on Web"), isEnabled: true)

        case let .opened(compartment, _):
            configureStage(
                dotColor: TotePalette.semanticSuccess,
                title: String(localized: "Door Opened"),
                titleColor: TotePalette.inkPrimary,
                hero: compartment.isEmpty ? nil : compartment,
                heroFont: ParcelTypography.compartmentHeroFont,
                heroColor: TotePalette.inkPrimary,
                message: String(localized: "Close the door after pickup")
            )
            applyPrimaryButton(
                title: String(localized: "Mark as Picked Up"),
                isLoading: false,
                isEnabled: true
            )
            applySecondaryButton(title: String(localized: "Open Again"), isEnabled: canUnlock)

        case let .unconfirmed(message):
            let guidance = String(localized: "Check the door before trying again")
            let body = message.isEmpty ? guidance : "\(message)\n\(guidance)"
            configureStage(
                dotColor: TotePalette.semanticWarning,
                title: String(localized: "Door May Be Open"),
                titleColor: TotePalette.semanticWarning,
                hero: nil,
                message: body
            )
            applyPrimaryButton(
                title: String(localized: "Mark as Picked Up"),
                isLoading: false,
                isEnabled: true
            )
            applySecondaryButton(title: String(localized: "Open Again"), isEnabled: canUnlock)

        case let .paymentRequired(_, amount, overdueDays):
            let body = if !overdueDays.isEmpty {
                String(localized: "Overdue by \(overdueDays) days. Pay in Yixiaoji on WeChat first.")
            } else {
                String(localized: "Pay in Yixiaoji on WeChat first.")
            }
            configureStage(
                dotColor: TotePalette.semanticWarning,
                title: String(localized: "Overdue Fee Due"),
                titleColor: TotePalette.semanticWarning,
                hero: amount.isEmpty ? nil : "¥\(amount)",
                heroFont: ParcelTypography.overdueAmountFont,
                heroColor: TotePalette.semanticWarning,
                message: body
            )
            applyPrimaryButton(
                title: String(localized: "Copy Pickup Code"),
                isLoading: false,
                isEnabled: true
            )
            applySecondaryButton(title: String(localized: "Open Yixiaoji on Web"), isEnabled: true)

        case let .failed(message, isSessionExpired):
            configureStage(
                dotColor: nil,
                title: isSessionExpired
                    ? String(localized: "Session Expired")
                    : String(localized: "Couldn’t Open Locker"),
                titleColor: TotePalette.semanticDanger,
                hero: nil,
                message: message
            )
            applyPrimaryButton(
                title: isSessionExpired
                    ? String(localized: "Sign In Again")
                    : String(localized: "Try Again"),
                isLoading: false,
                isEnabled: isSessionExpired || canUnlock
            )
            applySecondaryButton(title: String(localized: "Open Yixiaoji on Web"), isEnabled: true)
        }
    }

    func configureStage(
        dotColor: UIColor?,
        title: String,
        titleColor: UIColor,
        hero: String?,
        heroFont: UIFont = ParcelTypography.compartmentHeroFont,
        heroColor: UIColor = TotePalette.inkPrimary,
        message: String?
    ) {
        stageView.isHidden = false
        if let dotColor {
            stageDotView.backgroundColor = dotColor
            stageDotView.isHidden = false
        } else {
            stageDotView.isHidden = true
        }
        stageTitleLabel.text = title
        stageTitleLabel.textColor = titleColor

        if let hero, !hero.isEmpty {
            stageHeroLabel.isHidden = false
            stageHeroLabel.attributedText = NSAttributedString(
                string: hero,
                attributes: [
                    .font: heroFont,
                    .foregroundColor: heroColor,
                    .kern: -1.2,
                ]
            )
        } else {
            stageHeroLabel.isHidden = true
            stageHeroLabel.attributedText = nil
        }

        if let message, !message.isEmpty {
            stageMessageLabel.isHidden = false
            stageMessageLabel.text = message
        } else {
            stageMessageLabel.isHidden = true
            stageMessageLabel.text = nil
        }
    }

    func applyPrimaryButton(title: String, isLoading: Bool, isEnabled: Bool) {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        let active = isEnabled && !isLoading
        config.baseBackgroundColor = active || isLoading ? TotePalette.primaryFill : TotePalette.surfaceSubtle
        config.baseForegroundColor = active || isLoading ? TotePalette.primaryForeground : TotePalette.inkMuted
        var attr = AttributedString(title)
        attr.font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 15.5, weight: .semibold),
            maximumPointSize: 22
        )
        config.attributedTitle = attr
        config.showsActivityIndicator = isLoading
        config.imagePadding = 8
        config.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 20, bottom: 13, trailing: 20)
        primaryButton.configuration = config
        primaryButton.isEnabled = active
    }

    func applySecondaryButton(title: String, isEnabled: Bool) {
        var config = UIButton.Configuration.plain()
        config.baseForegroundColor = TotePalette.inkSecondary
        var attr = AttributedString(title)
        attr.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .medium),
            maximumPointSize: 20
        )
        config.attributedTitle = attr
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        secondaryButton.configuration = config
        secondaryButton.isEnabled = isEnabled
    }

    func updateSheetDetentsIfNeeded() {
        guard let sheet = navigationController?.sheetPresentationController else { return }
        let shouldExpand: Bool = switch unlockState {
        case .opened, .paymentRequired, .unconfirmed, .failed:
            true
        case .ready, .unlocking:
            traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        }
        if shouldExpand, sheet.selectedDetentIdentifier != .large {
            sheet.animateChanges {
                sheet.selectedDetentIdentifier = .large
            }
        }
    }
}
