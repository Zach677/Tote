@testable import App
import Foundation
import Testing
import UIKit

struct FeedbackViewControllerTests {
    @Test
    func validatesInputRespectsMaxImagesAndSubmitsOnlyFinalSelection() async {
        let env = TestEnvironment()
        defer { env.cleanup() }

        let controller = FeedbackViewController(dependencies: env.dependencies)
        controller.loadViewIfNeeded()

        #expect(!controller.canSend)

        // Adding images enables Send even without text; capped at 4 images.
        let img1 = Self.makeTinyImage(color: .systemRed)
        let img2 = Self.makeTinyImage(color: .systemGreen)
        let img3 = Self.makeTinyImage(color: .systemBlue)
        let img4 = Self.makeTinyImage(color: .systemOrange)
        let img5 = Self.makeTinyImage(color: .systemPurple)
        controller.appendImages([img1, img2, img3, img4, img5])
        #expect(controller.selectedImages.count == FeedbackConfig.maximumImages)
        #expect(controller.canSend)

        // Removing images before send ensures removed photos are never submitted.
        controller.removeImage(at: 0)
        controller.removeImage(at: 0)
        controller.removeImage(at: 0)
        #expect(controller.selectedImages.count == 1)

        // Removing the last image disables Send when message is blank.
        controller.removeImage(at: 0)
        #expect(controller.selectedImages.isEmpty)
        #expect(!controller.canSend)

        // Re-adding one image + text sends only that final image and text.
        let finalImage = Self.makeTinyImage(color: .systemTeal)
        controller.appendImages([finalImage])
        controller.updateMessage("Synthetic feedback body")
        #expect(controller.canSend)

        var sentCallbackCount = 0
        controller.onFeedbackSent = { sentCallbackCount += 1 }

        let succeeded = await controller.submitFeedback()
        #expect(succeeded)
        #expect(sentCallbackCount == 1)
        #expect(env.feedback.submissions.count == 1)
        #expect(env.feedback.submissions[0].message == "Synthetic feedback body")
        #expect(env.feedback.submissions[0].images.count == 1)
        #expect(env.feedback.submissions[0].images[0] === finalImage)
    }

    @Test
    func locksPresentationWhileSendingAndPreservesDraftOnFailure() async throws {
        let env = TestEnvironment()
        defer { env.cleanup() }

        env.feedback.sendDelay = .milliseconds(40)
        env.feedback.sendError = FeedbackError.serverError("Temporarily unavailable")

        let controller = FeedbackViewController(dependencies: env.dependencies)
        let nav = UINavigationController(rootViewController: controller)
        controller.loadViewIfNeeded()

        let img = Self.makeTinyImage(color: .systemIndigo)
        controller.updateMessage("Keep this message on error")
        controller.appendImages([img])

        let sendTask = Task { await controller.submitFeedback() }
        try await Task.sleep(for: .milliseconds(10))

        #expect(controller.isSending)
        #expect(controller.isModalInPresentation)
        #expect(nav.isModalInPresentation)
        #expect(controller.navigationItem.leftBarButtonItem?.isEnabled == false)
        // Removing image while sending is ignored.
        controller.removeImage(at: 0)
        #expect(controller.selectedImages.count == 1)

        let succeeded = await sendTask.value
        #expect(!succeeded)
        #expect(!controller.isSending)
        // Draft is preserved on failure, so interactive swipe-dismiss remains gated behind discard confirmation.
        #expect(controller.hasUnsavedDraft)
        #expect(controller.isModalInPresentation)
        #expect(nav.isModalInPresentation)
        #expect(controller.navigationItem.leftBarButtonItem?.isEnabled == true)
        #expect(controller.errorMessage == "Temporarily unavailable")
        #expect(controller.messageText == "Keep this message on error")
        #expect(controller.selectedImages.count == 1)
        #expect(controller.canSend)

        // Clearing the draft unlocks modal swipe-to-dismiss.
        controller.updateMessage("")
        controller.removeImage(at: 0)
        #expect(!controller.hasUnsavedDraft)
        #expect(!controller.isModalInPresentation)
        #expect(!nav.isModalInPresentation)
    }

    private static func makeTinyImage(color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16), format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
    }
}
