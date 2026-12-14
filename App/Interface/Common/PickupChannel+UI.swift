import Core
import UIKit

extension PickupChannel {
    var localizedName: String {
        switch self {
        case .station:
            String(localized: "Station")
        case .locker:
            String(localized: "Locker")
        case .jd:
            String(localized: "JD")
        case .sfExpress:
            String(localized: "SF Express")
        case .other:
            String(localized: "Other")
        }
    }

    var symbolName: String {
        switch self {
        case .station:
            "storefront"
        case .locker:
            "cabinet"
        case .jd:
            "cart"
        case .sfExpress:
            "airplane"
        case .other:
            "shippingbox"
        }
    }

    func symbolImage(pointSize: CGFloat = 15, weight: UIImage.SymbolWeight = .regular) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        return UIImage(systemName: symbolName, withConfiguration: configuration)
    }
}

extension PickedUpRetentionPolicy {
    var localizedTitle: String {
        switch self {
        case .sevenDays:
            String(localized: "7 Days")
        case .thirtyDays:
            String(localized: "30 Days")
        case .ninetyDays:
            String(localized: "90 Days")
        case .forever:
            String(localized: "Forever")
        }
    }
}
