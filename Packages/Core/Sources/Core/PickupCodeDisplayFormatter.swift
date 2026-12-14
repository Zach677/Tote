import Foundation

public enum PickupCodeDisplayFormatter {
    public struct OpticalSplit: Equatable, Sendable {
        public var prefix: String
        public var highlight: String

        public init(prefix: String, highlight: String) {
            self.prefix = prefix
            self.highlight = highlight
        }
    }

    /// Formats a pickup code for display only.
    /// Exactly 8 ASCII digits are grouped as `xxxx xxxx`; all other shapes remain unchanged.
    /// Clipboard copying must always use the raw `parcel.pickupCode` without spaces.
    public static func formattedDisplayCode(_ rawCode: String) -> String {
        let cleaned = ParcelNormalization.cleanDisplayCode(rawCode)
        guard cleaned.count == 8,
              cleaned.unicodeScalars.allSatisfy({ ("0" ... "9").contains(Character($0)) })
        else {
            return cleaned
        }
        return "\(cleaned.prefix(4)) \(cleaned.suffix(4))"
    }

    /// Splits a display code or tracking number into a lower-contrast prefix and a
    /// high-contrast optical suffix highlight (typically the final 4 digits or tail segment).
    public static func split(_ displayText: String) -> OpticalSplit {
        guard displayText.count > 4 else {
            return OpticalSplit(prefix: "", highlight: displayText)
        }

        if let lastSeparatorIndex = displayText.lastIndex(where: { $0 == "-" || $0 == " " }) {
            let tailStart = displayText.index(after: lastSeparatorIndex)
            let tail = String(displayText[tailStart...])
            if (2 ... 5).contains(tail.count) {
                let prefix = String(displayText[...lastSeparatorIndex])
                return OpticalSplit(prefix: prefix, highlight: tail)
            }
        }

        return OpticalSplit(
            prefix: String(displayText.dropLast(4)),
            highlight: String(displayText.suffix(4))
        )
    }

    /// Returns the short tail used in compact undo/copy toasts for coded parcels,
    /// or `nil` for tracking-only parcels.
    public static func shortTail(for parcel: Parcel) -> String? {
        guard parcel.hasPickupCode else { return nil }
        let display = formattedDisplayCode(parcel.pickupCode)
        let highlight = split(display).highlight
        return highlight.isEmpty ? nil : highlight
    }
}
