import UIKit

final class CopyToastView: UIView {
    private let containerView = UIView()
    private let messageLabel = UILabel()
    private let undoButton = UIButton(type: .system)
    private let stackView = UIStackView()

    private var hideTask: Task<Void, Never>?
    private var undoAction: (() -> Void)?

    private(set) var currentValue: String?
    private(set) var currentMessage: String?

    var isUndoVisible: Bool {
        undoAction != nil && !isHidden && alpha > 0
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayout()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        hideTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = bounds.height * 0.5
        containerView.layer.cornerRadius = radius
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
    }

    func show(copiedValue: String, holdDuration: TimeInterval = 1.5) {
        currentValue = copiedValue
        showMessage(String(localized: "Copied \(copiedValue)"), holdDuration: holdDuration)
    }

    func showMessage(_ message: String, holdDuration: TimeInterval = 1.5) {
        hideTask?.cancel()
        undoAction = nil
        currentMessage = message
        messageLabel.text = message
        undoButton.isHidden = true
        isUserInteractionEnabled = false
        presentBanner(duration: holdDuration, announce: false)
    }

    func showUndo(message: String, onUndo: @escaping () -> Void) {
        hideTask?.cancel()
        currentValue = nil
        currentMessage = message
        undoAction = onUndo
        messageLabel.text = message
        undoButton.isHidden = false
        isUserInteractionEnabled = true

        let duration: TimeInterval = UIAccessibility.isVoiceOverRunning ? 7.0 : 3.5
        presentBanner(duration: duration, announce: true)
    }

    func triggerUndo() {
        guard let action = undoAction else { return }
        dismiss(animated: true)
        action()
    }

    func dismiss(animated: Bool = true) {
        hideTask?.cancel()
        hideTask = nil
        undoAction = nil
        isUserInteractionEnabled = false

        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            alpha = 0
            transform = .identity
            isHidden = true
            currentValue = nil
            currentMessage = nil
            undoButton.isHidden = true
        }

        guard animated, !isHidden else {
            finish()
            return
        }

        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseIn],
            animations: {
                self.alpha = 0
                if !UIAccessibility.isReduceMotionEnabled {
                    self.transform = CGAffineTransform(translationX: 0, y: 4)
                }
            },
            completion: { [weak self] finished in
                guard let self, finished, alpha == 0 else { return }
                finish()
            }
        )
    }
}

private extension CopyToastView {
    func configureLayout() {
        isUserInteractionEnabled = false
        alpha = 0
        isHidden = true

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 6)

        containerView.translatesAutoresizingMaskIntoConstraints = false
        containerView.backgroundColor = TotePalette.toastBackground
        containerView.clipsToBounds = true
        containerView.layer.cornerCurve = .continuous
        containerView.layer.borderWidth = 0.5
        containerView.layer.borderColor = UIColor.white.withAlphaComponent(0.10).cgColor

        messageLabel.font = ParcelTypography.toastFont
        messageLabel.textColor = TotePalette.toastForeground
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.numberOfLines = 1
        messageLabel.lineBreakMode = .byTruncatingMiddle

        var undoConfig = UIButton.Configuration.plain()
        undoConfig.baseForegroundColor = TotePalette.toastAction
        var titleAttr = AttributedString(String(localized: "Undo"))
        titleAttr.font = ParcelTypography.toastActionFont
        undoConfig.attributedTitle = titleAttr
        undoConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 4)
        undoButton.configuration = undoConfig
        undoButton.isHidden = true
        undoButton.setContentHuggingPriority(.required, for: .horizontal)
        undoButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        undoButton.addAction(
            UIAction { [weak self] _ in
                self?.triggerUndo()
            },
            for: .touchUpInside
        )

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 12
        stackView.addArrangedSubview(messageLabel)
        stackView.addArrangedSubview(undoButton)

        addSubview(containerView)
        containerView.addSubview(stackView)

        let maxWidth = widthAnchor.constraint(lessThanOrEqualToConstant: 350)
        maxWidth.priority = UILayoutPriority(950)

        NSLayoutConstraint.activate([
            maxWidth,
            containerView.topAnchor.constraint(equalTo: topAnchor),
            containerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            containerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            containerView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),

            stackView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 4),
            stackView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -4),
            stackView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 18),
            stackView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -14),
        ])
    }

    func presentBanner(duration: TimeInterval, announce: Bool) {
        isHidden = false
        if !UIAccessibility.isReduceMotionEnabled {
            transform = CGAffineTransform(translationX: 0, y: 6)
        } else {
            transform = .identity
        }

        UIView.animate(
            withDuration: 0.16,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseOut]
        ) {
            self.alpha = 1
            self.transform = .identity
        }

        if announce, let currentMessage {
            UIAccessibility.post(notification: .announcement, argument: currentMessage)
        }

        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss(animated: true)
        }
    }
}
