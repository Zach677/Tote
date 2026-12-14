import Foundation

nonisolated enum PresetShortcut: String, CaseIterable, Hashable, Sendable {
    case captureScreen
    case importScreenshot
    case importClipboard
    case importSMS

    static var secondaryShortcuts: [PresetShortcut] {
        [.captureScreen, .importScreenshot, .importClipboard]
    }

    var iCloudURL: URL {
        switch self {
        case .captureScreen:
            URL(string: "https://www.icloud.com/shortcuts/39ca338a7d714caf90618ad38c93c7ba")!
        case .importScreenshot:
            URL(string: "https://www.icloud.com/shortcuts/af9f8059beed4b49926713482308dde2")!
        case .importClipboard:
            URL(string: "https://www.icloud.com/shortcuts/8ffade53384c42c48aa39aa377c6a013")!
        case .importSMS:
            URL(string: "https://www.icloud.com/shortcuts/e2eb728b5f0a4511a700e6174b47dd53")!
        }
    }

    var title: String {
        switch self {
        case .captureScreen:
            String(localized: "Scan Screenshot")
        case .importScreenshot:
            String(localized: "Import Photo")
        case .importClipboard:
            String(localized: "Import Clipboard")
        case .importSMS:
            String(localized: "Import SMS Shortcut")
        }
    }

    var subtitle: String {
        switch self {
        case .captureScreen:
            String(localized: "Assign to Action Button or Back Tap")
        case .importScreenshot:
            String(localized: "Run from Share Sheet or Photos")
        case .importClipboard:
            String(localized: "Extract codes from copied SMS")
        case .importSMS:
            String(localized: "Use with a Message automation to save pickup SMS silently")
        }
    }
}
