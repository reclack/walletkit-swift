import Foundation

/// Where a payment has got to.
public enum PaymentStage: Sendable {
    case checking
    case approving
    case waitingForApproval
    case signing
    case submitted
    case confirming
    /// Reclack says the merchant has been paid.
    case settled
}

/// One step of progress, for a screen to narrate.
public struct PaymentProgress: Sendable {
    public let stage: PaymentStage
    public let txHash: String?
    public let confirmation: Confirmation?

    public init(
        _ stage: PaymentStage,
        txHash: String? = nil,
        confirmation: Confirmation? = nil
    ) {
        self.stage = stage
        self.txHash = txHash
        self.confirmation = confirmation
    }
}

/// Runs a payment: approve if needed, sign, hand the hash to Reclack, and
/// keep asking until it says the chain agrees.
///
/// The order is the hosted checkout's, because the two sign the same terms
/// against the same contract.
public struct PaymentRunner: Sendable {
    public init(
        connector: WalletConnector,
        client: ReclackClient,
        planner: PaymentPlanner = PaymentPlanner(),
        poll: Duration = .seconds(3),
        deadline: Duration = .seconds(180)
    ) {
        self.connector = connector
        self.client = client
        self.planner = planner
        self.poll = poll
        self.deadline = deadline
    }

    let connector: WalletConnector
    let client: ReclackClient
    let planner: PaymentPlanner
    let poll: Duration
    let deadline: Duration

    /// Pays a checkout, reporting each step as it happens.
    ///
    /// The last value is only `.settled` when Reclack says so. A submitted
    /// transaction is never reported as a payment.
    public func pay(
        checkout: Checkout,
        network: CheckoutNetwork,
        payer: String
    ) -> AsyncThrowingStream<PaymentProgress, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    try await run(
                        checkout: checkout,
                        network: network,
                        payer: payer,
                        report: { continuation.yield($0) }
                    )
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func run(
        checkout: Checkout,
        network: CheckoutNetwork,
        payer: String,
        report: (PaymentProgress) -> Void
    ) async throws {
        report(PaymentProgress(.checking))

        var allowance = "0"
        if checkout.isSubscription, !network.contractAddress.isEmpty {
            allowance = await readAllowance(
                token: network.tokenAddress,
                owner: payer,
                spender: network.contractAddress
            )
        }

        let plan = try planner.plan(
            checkout: checkout,
            network: network,
            payer: payer,
            allowance: allowance
        )

        var paymentHash: String?
        for action in plan.actions {
            let approval = action.kind == "approval"
            report(PaymentProgress(approval ? .approving : .signing))

            let hash = try await connector.sendTransaction(
                to: action.to,
                data: action.data,
                value: nil
            )

            if approval {
                // Waited for, not assumed: subscribing against an allowance
                // that has not landed reverts, and the person sees a failure
                // they did nothing to cause.
                report(PaymentProgress(.waitingForApproval, txHash: hash))
                guard await mined(hash) else {
                    throw WalletKitError(
                        .walletRejected,
                        "The approval did not go through. Nothing was charged."
                    )
                }
                continue
            }

            report(PaymentProgress(.submitted, txHash: hash))
            paymentHash = hash
            guard await mined(hash) else {
                throw WalletKitError(
                    .unknown,
                    "The transaction failed onchain. Nothing was charged."
                )
            }
        }

        guard let paymentHash else {
            throw WalletKitError(.unknown, "This payment had nothing to sign.")
        }

        report(PaymentProgress(.confirming, txHash: paymentHash))

        let until = ContinuousClock.now.advanced(by: deadline)
        while ContinuousClock.now < until {
            let result = try await client.confirmCheckout(
                reference: checkout.reference,
                txHash: paymentHash,
                network: network.network,
                wallet: await connector.name
            )
            if result.settled {
                report(
                    PaymentProgress(
                        .settled,
                        txHash: paymentHash,
                        confirmation: result
                    )
                )
                return
            }
            report(
                PaymentProgress(
                    .confirming,
                    txHash: paymentHash,
                    confirmation: result
                )
            )
            try await Task.sleep(for: poll)
        }

        // Out of patience, not out of luck: the chain has it, and Reclack
        // will record it. Said that way rather than as a failure.
        throw WalletKitError(
            .unknown,
            "Your payment went through, but we are still confirming it. "
                + "It will appear shortly."
        )
    }

    /// Reads what the manager may already pull from the payer's balance.
    private func readAllowance(
        token: String,
        owner: String,
        spender: String
    ) async -> String {
        guard
            let owner = try? ABI.addressWord(owner),
            let spender = try? ABI.addressWord(spender),
            let raw = try? await connector.ethCall(
                to: token,
                data: ABI.calldata(Selectors.allowance, [owner, spender])
            )
        else { return "0" }

        let hex = raw.hasPrefix("0x") ? String(raw.dropFirst(2)) : raw
        return hex.isEmpty ? "0" : (decimalString(fromHex: hex) ?? "0")
    }

    /// Polls for the receipt and reports whether the chain accepted it.
    private func mined(_ hash: String) async -> Bool {
        let until = ContinuousClock.now.advanced(by: deadline)
        while ContinuousClock.now < until {
            if let receipt = try? await connector.receipt(hash),
               let status = receipt["status"] {
                // 0x1 succeeded, 0x0 reverted. Anything else is not a yes.
                return status == "0x1" || status == "1"
            }
            try? await Task.sleep(for: poll)
        }
        return false
    }
}
