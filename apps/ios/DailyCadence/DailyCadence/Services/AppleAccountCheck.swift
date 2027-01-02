import AuthenticationServices
import UIKit

/// Asks the person to confirm with Apple and hands back Apple's one-time code.
/// The `delete-account` function needs one to end the link between their Apple
/// Account and the app. The code is good for five minutes.
@MainActor
final class AppleAccountCheck: NSObject {
    struct NoCode: Error {}

    private var waiting: CheckedContinuation<String, any Error>?

    /// - Parameter appleUserID: the Apple Account the app's account belongs to.
    static func code(for appleUserID: String) async throws -> String {
        let check = AppleAccountCheck()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.user = appleUserID
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = check
        controller.presentationContextProvider = check
        // The controller doesn't keep its delegate.
        defer { withExtendedLifetime(check) {} }
        return try await withCheckedThrowingContinuation { continuation in
            check.waiting = continuation
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<String, any Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }
}

extension AppleAccountCheck: ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor(windowScene: scenes[0])
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        guard let code = credential?.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }) else {
            return finish(.failure(NoCode()))
        }
        finish(.success(code))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        finish(.failure(error))
    }
}
