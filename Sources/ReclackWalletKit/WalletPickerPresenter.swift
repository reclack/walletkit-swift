#if os(iOS) && canImport(UIKit) && canImport(SwiftUI)
import SwiftUI
import UIKit

/// Opens the picker over whatever is on screen and waits for a choice.
///
/// For an app that is not written in SwiftUI, or one that connects from a
/// place that has no view: a connector is asked for a wallet from inside a
/// payment, and threading a binding through that is a worse seam than this.
/// A SwiftUI app can present `WalletPicker` itself instead.
///
/// Returns nil when the sheet was dismissed without a choice. Somebody
/// closing it is an answer, not a failure.
@MainActor
public func showWalletPicker(
    wallets: [CatalogWallet],
    installed: Set<String> = [],
    family: ChainFamily? = nil,
    theme: WalletKitTheme = WalletKitTheme(),
    title: String = "Choose a wallet",
    from presenter: UIViewController? = nil
) async -> CatalogWallet? {
    guard let host = presenter ?? topViewController() else { return nil }

    let model = WalletPickerModel(
        wallets: wallets, installed: installed, family: family
    )

    return await withCheckedContinuation { continuation in
        // Resumed exactly once, whichever way the sheet ends: a dismissal
        // after a choice would otherwise resume it a second time and trap.
        let box = ResumeOnce(continuation)

        let controller = UIHostingController(
            rootView: WalletPicker(
                model: model,
                theme: theme,
                title: title,
                onChoose: { wallet in
                    box.finish(wallet)
                }
            )
        )
        controller.view.backgroundColor = .clear
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = false
            sheet.preferredCornerRadius = (theme.radius ?? 18) + 8
        }

        box.onFinish = { [weak controller] in
            controller?.dismiss(animated: true)
        }
        // A swipe down reaches neither closure above, so the dismissal
        // itself has to answer: the sheet is the only thing that knows.
        let delegate = DismissWatcher { box.finish(nil) }
        box.keep(delegate)
        controller.presentationController?.delegate = delegate

        host.present(controller, animated: true)
    }
}

/// Resumes a continuation once and then ignores every later attempt.
@MainActor
private final class ResumeOnce {
    init(_ continuation: CheckedContinuation<CatalogWallet?, Never>) {
        self.continuation = continuation
    }

    private var continuation: CheckedContinuation<CatalogWallet?, Never>?
    private var held: AnyObject?

    var onFinish: (() -> Void)?

    /// Holds the dismissal delegate, which UIKit keeps only weakly.
    func keep(_ object: AnyObject) { held = object }

    func finish(_ wallet: CatalogWallet?) {
        guard let continuation else { return }
        self.continuation = nil
        if wallet != nil { onFinish?() }
        continuation.resume(returning: wallet)
    }
}

/// Tells us the sheet went away without anybody choosing.
private final class DismissWatcher: NSObject, UIAdaptivePresentationControllerDelegate {
    init(_ dismissed: @escaping @MainActor () -> Void) {
        self.dismissed = dismissed
    }

    private let dismissed: @MainActor () -> Void

    func presentationControllerDidDismiss(_ controller: UIPresentationController) {
        MainActor.assumeIsolated { dismissed() }
    }
}

#endif
