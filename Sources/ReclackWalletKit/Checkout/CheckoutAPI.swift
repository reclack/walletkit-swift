import Foundation

#if canImport(UIKit)
import UIKit
#endif
#if canImport(SafariServices)
import SafariServices
#endif

/// Creating a checkout, and opening one.
///
/// The same four things the browser package does: initialize, url, redirect
/// and launch. What differs is where a launched checkout opens and how it
/// comes back, because a phone has no iframe to talk to.
public struct CheckoutAPI: Sendable {
    public init(client: ReclackClient, origin: String, publicKey: String? = nil) {
        self.client = client
        self.origin = origin
        self.publicKey = publicKey
    }

    let client: ReclackClient
    let origin: String
    let publicKey: String?

    /// Reads a checkout your server created.
    public func read(_ reference: String) async throws -> Checkout {
        try await client.checkout(reference)
    }

    /// Opens a checkout from the app, with the publishable key.
    ///
    /// For an app with no server of its own to call. One that has should
    /// create the session with its secret key and hand the reference down:
    /// it can set terms this cannot.
    public func initialize(_ params: CheckoutParams) async throws -> CheckoutSession {
        guard let key = publicKey?.trimmingCharacters(in: .whitespaces),
              !key.isEmpty
        else {
            throw WalletKitError(
                .invalidRequest,
                "checkout.initialize needs a publishable key. Pass publicKey, "
                    + "or create the session on your server and launch its "
                    + "reference."
            )
        }
        return try await client.createCheckout(params, publicKey: key)
    }

    /// Where the hosted checkout for this reference is.
    public func url(_ reference: String, theme: WalletKitTheme? = nil) -> URL {
        let base = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        let escaped = reference.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed
        ) ?? reference
        // The only thing a redirect can carry: there is no frame to send an
        // init message to, so the palette travels in the address.
        let mode = theme?.hostedMode
        let text = mode == nil
            ? "\(base)/\(escaped)"
            : "\(base)/\(escaped)?theme=\(mode!)"
        return URL(string: text)!
    }

    /// Sends the payer to the hosted checkout and forgets about it.
    ///
    /// Use `launch` where you want to know how it ended.
    @MainActor
    @discardableResult
    public func redirect(
        _ reference: String,
        theme: WalletKitTheme? = nil,
        mode: CheckoutLaunchMode = .inApp
    ) -> Bool {
        open(url(reference, theme: theme), mode)
    }

    /// Opens the hosted checkout and hands back something that finishes.
    ///
    /// Completion arrives through the checkout's own `redirect_url`: point
    /// it at your deep link, and give the url you receive to
    /// `LaunchedCheckout.complete`.
    @MainActor
    public func launch(
        _ reference: String,
        options: LaunchOptions = LaunchOptions()
    ) -> LaunchedCheckout {
        let target = url(reference, theme: options.theme)
        let launched = LaunchedCheckout(
            reference: reference,
            url: target,
            options: options
        )

        guard open(target, options.mode) else {
            launched.finish(
                CheckoutOutcome(
                    status: .failed,
                    reference: reference,
                    message: "The checkout could not be opened on this device."
                )
            )
            return launched
        }

        options.onReady?(reference)
        return launched
    }

    @MainActor
    private func open(_ url: URL, _ mode: CheckoutLaunchMode) -> Bool {
        #if canImport(UIKit) && canImport(SafariServices) && !os(watchOS)
        guard mode == .inApp, let presenter = Self.topViewController() else {
            #if canImport(UIKit)
            UIApplication.shared.open(url)
            return true
            #else
            return false
            #endif
        }
        presenter.present(SFSafariViewController(url: url), animated: true)
        return true
        #else
        // macOS and anything without UIKit: the caller presents it. The url
        // is on the handle, which is the whole surface they need.
        return false
        #endif
    }

    #if canImport(UIKit) && !os(watchOS)
    /// Whatever is on screen, so the tab appears over it rather than under.
    static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    #endif
}
