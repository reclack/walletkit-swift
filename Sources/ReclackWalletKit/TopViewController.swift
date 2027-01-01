#if canImport(UIKit) && !os(watchOS)
import UIKit

/// The view controller a sheet or a tab should come out of.
///
/// Walked from the key window rather than taken from the caller, because the
/// caller is often a connector with no view of its own. On the main actor,
/// which is where UIKit answers these questions.
@MainActor
func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }

    var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
    while let presented = top?.presentedViewController {
        top = presented
    }
    return top
}
#endif
