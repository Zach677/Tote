import Core
import UIKit

final class YixiaojiLoginViewController: UIViewController {
    let dependencies: AppDependencies
    let onSignedIn: (YixiaojiSession) -> Void

    private(set) var username = ""
    private(set) var password = ""
    private(set) var isSubmitting = false
    private(set) var errorMessage: String?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let usernameLabel = UILabel()
    private let usernameField = UITextField()
    private let usernameHairline = HairlineView()
    private let passwordLabel = UILabel()
    private let passwordField = UITextField()
    private let passwordHairline = HairlineView()
    private let footerLabel = UILabel()
    private var signInButton: UIBarButtonItem!
    private var loginTask: Task<Void, Never>?

    var isSignInEnabled: Bool {
        !isSubmitting
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    init(
        dependencies: AppDependencies,
        initialUsername: String = "",
        onSignedIn: @escaping (YixiaojiSession) -> Void
    ) {
        self.dependencies = dependencies
        username = initialUsername
        self.onSignedIn = onSignedIn
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loginTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = TotePalette.paper
        configureNavigationBar()
        configureLayout()
        updateUIState()
    }

    func updateUsername(_ value: String) {
        username = value
        if usernameField.text != value {
            usernameField.text = value
        }
        errorMessage = nil
        updateUIState()
    }

    func updatePassword(_ value: String) {
        password = value
        if passwordField.text != value {
            passwordField.text = value
        }
        errorMessage = nil
        updateUIState()
    }

    func focusPasswordField() {
        passwordField.becomeFirstResponder()
    }

    @discardableResult
    func submitLogin() async -> Bool {
        guard isSignInEnabled else { return false }
        view.endEditing(true)
        isSubmitting = true
        errorMessage = nil
        updateUIState()

        defer {
            isSubmitting = false
            updateUIState()
        }

        do {
            let session = try await dependencies.yixiaoji.login(username: username, password: password)
            onSignedIn(session)
            return true
        } catch let apiError as YixiaojiAPIError {
            errorMessage = Self.localizedErrorMessage(for: apiError)
            return false
        } catch {
            errorMessage = String(localized: "Couldn’t sign in. Check your connection and try again.")
            return false
        }
    }
}

private extension YixiaojiLoginViewController {
    func configureNavigationBar() {
        title = String(localized: "Sign In to Yixiaoji")
        navigationItem.largeTitleDisplayMode = .never

        signInButton = UIBarButtonItem.makePrimaryCapsuleItem(
            title: String(localized: "Sign In"),
            isEnabled: isSignInEnabled
        ) { [weak self] in
            self?.handleSignInTapped()
        }
        navigationItem.rightBarButtonItem = signInButton
    }

    func configureLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.backgroundColor = TotePalette.paper
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 0
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
        ])

        let usernameRow = makeFieldRow(
            label: usernameLabel,
            title: String(localized: "Account"),
            field: usernameField,
            text: username,
            placeholder: String(localized: "Phone or username"),
            isSecure: false,
            contentType: .username,
            returnKeyType: .next,
            hairline: usernameHairline,
            onChange: { [weak self] text in
                self?.updateUsername(text)
            },
            onReturn: { [weak self] in
                self?.focusPasswordField()
            }
        )

        let passwordRow = makeFieldRow(
            label: passwordLabel,
            title: String(localized: "Password"),
            field: passwordField,
            text: password,
            placeholder: String(localized: "Password"),
            isSecure: true,
            contentType: .password,
            returnKeyType: .go,
            hairline: passwordHairline,
            onChange: { [weak self] text in
                self?.updatePassword(text)
            },
            onReturn: { [weak self] in
                self?.handleSignInTapped()
            }
        )

        footerLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            maximumPointSize: 18
        )
        footerLabel.adjustsFontForContentSizeCategory = true
        footerLabel.numberOfLines = 0

        contentStack.addArrangedSubview(usernameRow)
        contentStack.addArrangedSubview(passwordRow)
        contentStack.setCustomSpacing(14, after: passwordRow)
        contentStack.addArrangedSubview(footerLabel)
    }

    func makeFieldRow(
        label: UILabel,
        title: String,
        field: UITextField,
        text: String,
        placeholder: String,
        isSecure: Bool,
        contentType: UITextContentType,
        returnKeyType: UIReturnKeyType,
        hairline: HairlineView,
        onChange: @escaping (String) -> Void,
        onReturn: @escaping () -> Void
    ) -> UIView {
        let row = UIControl()
        row.addAction(
            UIAction { _ in
                field.becomeFirstResponder()
            },
            for: .touchUpInside
        )

        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = title
        label.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .regular),
            maximumPointSize: 18
        )
        label.textColor = TotePalette.inkMuted
        label.adjustsFontForContentSizeCategory = true
        label.isUserInteractionEnabled = false

        field.translatesAutoresizingMaskIntoConstraints = false
        field.text = text
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: TotePalette.inkMuted]
        )
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = TotePalette.inkPrimary
        field.adjustsFontForContentSizeCategory = true
        field.isSecureTextEntry = isSecure
        field.textContentType = contentType
        field.returnKeyType = returnKeyType
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.clearButtonMode = .whileEditing
        field.addAction(
            UIAction { _ in
                onChange(field.text ?? "")
            },
            for: .editingChanged
        )
        field.addAction(
            UIAction { _ in
                onReturn()
            },
            for: .primaryActionTriggered
        )

        row.addSubview(label)
        row.addSubview(field)
        row.addSubview(hairline)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: row.topAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: row.trailingAnchor),

            field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 6),
            field.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            field.bottomAnchor.constraint(equalTo: hairline.topAnchor, constant: -10),

            hairline.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])

        return row
    }

    func updateUIState() {
        if isSubmitting {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = TotePalette.inkSecondary
            spinner.startAnimating()
            navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            signInButton?.updatePrimaryCapsule(title: String(localized: "Sign In"), isEnabled: isSignInEnabled)
            navigationItem.rightBarButtonItem = signInButton
        }

        if let errorMessage, !errorMessage.isEmpty {
            footerLabel.text = errorMessage
            footerLabel.textColor = TotePalette.semanticDanger
        } else {
            footerLabel.text = String(localized: "Your Yixiaoji session is stored only in iOS Keychain on this iPhone.")
            footerLabel.textColor = TotePalette.inkMuted
        }
    }

    @objc func handleSignInTapped() {
        guard isSignInEnabled else { return }
        loginTask?.cancel()
        loginTask = Task { [weak self] in
            _ = await self?.submitLogin()
        }
    }

    static func localizedErrorMessage(for error: YixiaojiAPIError) -> String {
        switch error {
        case let .invalidCredentials(message):
            message.isEmpty ? String(localized: "Invalid account or password.") : message
        case .storageError:
            String(localized: "Couldn’t save your session securely. Please try again.")
        case let .serverError(message), let .sessionExpired(message):
            message.isEmpty ? String(localized: "Couldn’t sign in. Please try again.") : message
        case .notSignedIn, .missingCabinetSelection, .unlockUnconfirmed, .invalidResponse, .networkError:
            String(localized: "Couldn’t sign in. Check your connection and try again.")
        }
    }
}
