import Foundation

/// What a checkout sells, for a session this app creates itself.
///
/// A server that has a secret key should create the session there instead
/// and hand the app the reference: it can set terms this cannot.
public struct CheckoutParams: Encodable, Sendable {
    public init(
        priceId: String? = nil,
        amount: String? = nil,
        networks: [String]? = nil,
        customer: [String: String]? = nil,
        redirectUrl: String? = nil,
        feePayer: String? = nil,
        expiresIn: Int? = nil
    ) {
        self.priceId = priceId
        self.amount = amount
        self.networks = networks
        self.customer = customer
        self.redirectUrl = redirectUrl
        self.feePayer = feePayer
        self.expiresIn = expiresIn
    }

    /// The catalogue price this checkout sells. A recurring price makes
    /// paying it start a subscription, since the price carries the cadence.
    public let priceId: String?

    /// What to charge when no price is named, written the way it is read:
    /// "100.00", not base units. A string, because money does not survive a
    /// Double. A `priceId` wins over this.
    public let amount: String?

    /// The networks the payer may choose between, the first leading.
    public let networks: [String]?

    /// Whatever you know about who is paying. Shown, never trusted as
    /// identity: the wallet the chain records is what identifies a payer.
    public let customer: [String: String]?

    /// Where the payer goes once they have paid.
    ///
    /// On a phone this is how a hosted checkout gets back to you: set it to
    /// your own deep link and hand the incoming url to
    /// `LaunchedCheckout.complete`.
    public let redirectUrl: String?

    /// Who bears the fees on this checkout. The merchant by default.
    public let feePayer: String?

    /// How long the page stays payable, in seconds. Unguessable is not the
    /// same as valid forever.
    public let expiresIn: Int?

    // Plain names: the encoder converts to snake_case for us.
    enum CodingKeys: String, CodingKey {
        case priceId, amount, networks, customer, redirectUrl, feePayer
        case expiresIn
    }
}

/// A checkout that exists and can be paid.
public struct CheckoutSession: Decodable, Sendable {
    /// `chk_…`, which is what launch takes.
    public let reference: String

    /// The hosted page, for a caller that would rather redirect than embed.
    public let url: String

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The API calls the reference `id`; everything else here calls it a
        // reference, and one name is better than two for the same string.
        if let id = try container.decodeIfPresent(String.self, forKey: .id) {
            reference = id
        } else {
            reference = try container.decode(String.self, forKey: .reference)
        }
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case id, reference, url
    }
}
