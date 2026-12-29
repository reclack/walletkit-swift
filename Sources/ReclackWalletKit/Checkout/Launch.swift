import Foundation

/// Where the hosted checkout opens.
public enum CheckoutLaunchMode: Sendable {
    /// A browser tab over your app, as SFSafariViewController. The person
    /// stays in your app and comes back to it.
    case inApp

    /// Safari, as its own task. Use it where a wallet the payer relies on
    /// lives in that browser.
    case external
}

/// How a launched checkout ended.
public enum CheckoutStatus: Sendable {
    /// Paid, as far as this device knows. Move somebody along with it; never
    /// release what they bought. Fulfil on the webhook.
    case paid

    /// They closed it, or came back without paying.
    case cancelled

    /// The checkout reported a failure.
    case failed
}

/// What came back from a launched checkout.
public struct CheckoutOutcome: Sendable {
    public let status: CheckoutStatus
    public let reference: String?

    /// The transaction hash, where the return url carried one.
    public let transaction: String?

    /// What went wrong, for `.failed`.
    public let message: String?

    public var isPaid: Bool { status == .paid }

    public init(
        status: CheckoutStatus,
        reference: String? = nil,
        transaction: String? = nil,
        message: String? = nil
    ) {
        self.status = status
        self.reference = reference
        self.transaction = transaction
        self.message = message
    }
}

/// What a caller can say about a checkout it opens.
public struct LaunchOptions: Sendable {
    public init(
        mode: CheckoutLaunchMode = .inApp,
        theme: WalletKitTheme? = nil,
        onReady: (@Sendable (String) -> Void)? = nil,
        onSuccess: (@Sendable (CheckoutOutcome) -> Void)? = nil,
        onError: (@Sendable (String) -> Void)? = nil,
        onClose: (@Sendable () -> Void)? = nil
    ) {
        self.mode = mode
        self.theme = theme
        self.onReady = onReady
        self.onSuccess = onSuccess
        self.onError = onError
        self.onClose = onClose
    }

    public let mode: CheckoutLaunchMode

    /// How the page should look. Merchant branding wins over it.
    public let theme: WalletKitTheme?

    /// The page is open.
    public let onReady: (@Sendable (String) -> Void)?

    /// The payment went through, as far as this device knows.
    ///
    /// Use it to move somebody along, never to release what they bought: it
    /// reports what one device believes, and a device is not where money
    /// settles. Fulfil on the webhook.
    public let onSuccess: (@Sendable (CheckoutOutcome) -> Void)?

    public let onError: (@Sendable (String) -> Void)?

    /// They closed it, or came back without paying.
    public let onClose: (@Sendable () -> Void)?
}

/// A checkout that is open, and the way it finishes.
///
/// A phone has no iframe to listen to, so completion arrives the way the web
/// handles a redirect: the hosted page sends the payer to the checkout's
/// `redirect_url`. Point that at your own deep link and hand the url you
/// receive to `complete`.
@MainActor
public final class LaunchedCheckout {
    public let reference: String
    public let url: URL

    private let options: LaunchOptions
    private var outcome: CheckoutOutcome?
    private var waiting: [CheckedContinuation<CheckoutOutcome, Never>] = []

    init(reference: String, url: URL, options: LaunchOptions) {
        self.reference = reference
        self.url = url
        self.options = options
    }

    public var isDone: Bool { outcome != nil }

    /// Waits for the checkout to finish, one way or another.
    public var result: CheckoutOutcome {
        get async {
            if let outcome { return outcome }
            return await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// Reads the deep link the hosted page came back to.
    ///
    /// Anything the url does not say is read as cancelled rather than paid: a
    /// return somebody triggered by closing the tab must never look like
    /// money arriving.
    public func complete(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }

        let reference = value("reference") ?? self.reference
        let transaction = value("transaction") ?? value("tx")

        switch value("status")?.lowercased() {
        case "paid", "succeeded", "success":
            finish(
                CheckoutOutcome(
                    status: .paid,
                    reference: reference,
                    transaction: transaction
                )
            )
        case "failed", "error":
            finish(
                CheckoutOutcome(
                    status: .failed,
                    reference: reference,
                    message: value("message") ?? "The payment failed."
                )
            )
        default:
            finish(CheckoutOutcome(status: .cancelled, reference: reference))
        }
    }

    /// Gives up on this checkout, for a caller whose tab was dismissed.
    public func close() {
        finish(CheckoutOutcome(status: .cancelled, reference: reference))
    }

    /// Settles the result and fires the callback that matches it. Safe to
    /// call twice: a payer who pays and then closes the tab has still paid.
    func finish(_ value: CheckoutOutcome) {
        guard outcome == nil else { return }
        outcome = value

        for continuation in waiting { continuation.resume(returning: value) }
        waiting.removeAll()

        switch value.status {
        case .paid: options.onSuccess?(value)
        case .failed: options.onError?(value.message ?? "The payment failed.")
        case .cancelled: options.onClose?()
        }
    }
}
