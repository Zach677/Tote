import AppIntents
import Foundation
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    let dependencies: AppDependencies

    override init() {
        let dependencies = AppDependencies.live()
        self.dependencies = dependencies
        super.init()
        AppDependencyManager.shared.add(dependency: dependencies.parcelStore)
    }

    func application(
        _: UIApplication,
        didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            AirCrashReports.start(
                apiKey: FeedbackConfig.appKey,
                endpoint: FeedbackConfig.crashEndpoint,
                teamID: FeedbackConfig.teamID
            )
        }
        return true
    }
}
