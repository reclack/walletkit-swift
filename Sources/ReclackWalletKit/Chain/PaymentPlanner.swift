import Foundation

/// One thing the payer's wallet is asked to do.
public struct WalletAction: Sendable {
    /// `approval` or `payment`, so a screen can say which prompt is which.
    public let kind: String
    public let to: String
    public let data: String

    /// What to tell the person this prompt is for.
    public let describe: String
}

/// The calldata a checkout turns into, worked out before anything is signed.
public struct PaymentPlan: Sendable {
    public let actions: [WalletAction]
    public let network: CheckoutNetwork
}

/// Turns a checkout into wallet actions.
///
/// Mirrors the hosted checkout exactly: same selectors, same argument order,
/// same bounded approval. The two must agree, because they authorize the
/// same contract against the same terms.
public struct PaymentPlanner: Sendable {
    public init() {}

    /// Plans the transfer and subscription rails.
    ///
    /// `allowance` is what the manager may already pull, read from the chain
    /// before calling: an approval that is already enough is not asked for
    /// again.
    public func plan(
        checkout: Checkout,
        network: CheckoutNetwork,
        payer: String,
        allowance: String,
        now: Date = Date()
    ) throws -> PaymentPlan {
        guard network.isPayable else {
            throw WalletKitError(
                .unknown,
                "This payment is missing the details needed to pay it."
            )
        }

        // The relayed one-off rail signs an EIP-3009 authorization rather
        // than sending a transaction. Refused outright rather than paid some
        // other way: the merchant's fee comes out of that signature's terms.
        if checkout.rail == "once" {
            throw WalletKitError(
                .contractMissing,
                "This payment has to be completed in your browser for now."
            )
        }

        let settled = try amount(network.amountAtomic, checkout.amountAtomic)

        if checkout.rail == "transfer" {
            return PaymentPlan(
                actions: [
                    WalletAction(
                        kind: "payment",
                        to: network.tokenAddress,
                        data: ABI.calldata(Selectors.transfer, [
                            try ABI.addressWord(network.recipient),
                            try ABI.word(settled),
                        ]),
                        describe: "Send \(checkout.amount) \(checkout.currency)"
                    )
                ],
                network: network
            )
        }

        return PaymentPlan(
            actions: try subscription(
                checkout: checkout,
                network: network,
                allowance: allowance,
                settled: settled,
                now: now
            ),
            network: network
        )
    }

    private func subscription(
        checkout: Checkout,
        network: CheckoutNetwork,
        allowance: String,
        settled: String,
        now: Date
    ) throws -> [WalletAction] {
        guard !network.contractAddress.isEmpty else {
            throw WalletKitError(
                .unknown,
                "This subscription cannot be set up on \(network.network) yet."
            )
        }

        // Twelve is the fallback and a poor one: twelve of anything is
        // twelve days on a daily price and twelve years on a yearly one,
        // which is why billing sends the figure.
        let periods = checkout.approvalPeriods > 0 ? checkout.approvalPeriods : 12
        let required = multiply(settled, by: periods)
        var actions: [WalletAction] = []

        // Bounded, never unlimited: an unlimited allowance on a recurring
        // authorization means a contract bug or a stolen key drains the
        // wallet, where a bounded one caps the loss at what was agreed.
        if compare(allowance, required) < 0 {
            actions.append(
                WalletAction(
                    kind: "approval",
                    to: network.tokenAddress,
                    data: ABI.calldata(Selectors.approve, [
                        try ABI.addressWord(network.contractAddress),
                        try ABI.word(required),
                    ]),
                    describe: "Allow up to \(periods) payments"
                )
            )
        }

        // An offset from now, not a timestamp: the term runs from the charge
        // this transaction makes. Zero is the contract's spelling for no end.
        let endAt = checkout.termSeconds > 0
            ? String(Int(now.timeIntervalSince1970) + checkout.termSeconds)
            : "0"

        let metered = checkout.mode == "metered"
        let feeTo = network.feeBps == 0 && network.feeRecipient.isEmpty
            ? noFeeRecipient
            : network.feeRecipient

        actions.append(
            WalletAction(
                kind: "payment",
                to: network.contractAddress,
                data: ABI.calldata(Selectors.subscribeAndPay, [
                    try ABI.addressWord(network.recipient),
                    try ABI.word(settled),
                    try ABI.word(checkout.intervalSeconds),
                    try ABI.word(endAt),
                    try ABI.word(metered ? ChargeMode.metered : ChargeMode.fixed),
                    // Fixed must equal the amount; metered may be less.
                    try ABI.word(metered ? "0" : settled),
                    try ABI.word(network.feeBps),
                    try ABI.addressWord(feeTo),
                    ABI.externalRef(checkout.reference),
                ]),
                describe: "Subscribe and pay \(checkout.amount) \(checkout.currency)"
            )
        )

        return actions
    }

    private func amount(_ chainAmount: String, _ fallback: String) throws -> String {
        let raw = chainAmount.isEmpty ? fallback : chainAmount
        guard !raw.isEmpty, raw.allSatisfy(\.isNumber), raw.contains(where: { $0 != "0" })
        else {
            throw WalletKitError(.unknown, "This payment has no amount to charge.")
        }
        return raw
    }

    /// Decimal multiplication by hand: the amount is a uint256, and no
    /// Swift integer holds one.
    func multiply(_ decimal: String, by factor: Int) -> String {
        var digits = decimal.compactMap { $0.wholeNumberValue }.reversed().map { $0 }
        var carry = 0
        for index in digits.indices {
            let product = digits[index] * factor + carry
            digits[index] = product % 10
            carry = product / 10
        }
        while carry > 0 {
            digits.append(carry % 10)
            carry /= 10
        }
        let text = String(digits.reversed().map { Character(String($0)) })
        return text.drop(while: { $0 == "0" }).isEmpty ? "0" : String(text.drop(while: { $0 == "0" }))
    }

    /// Compares two decimal amounts without turning either into a number.
    func compare(_ left: String, _ right: String) -> Int {
        let a = left.drop(while: { $0 == "0" })
        let b = right.drop(while: { $0 == "0" })
        if a.count != b.count { return a.count < b.count ? -1 : 1 }
        if a == b { return 0 }
        return a.lexicographicallyPrecedes(b) ? -1 : 1
    }
}
