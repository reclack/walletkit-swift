# ReclackWalletKit (Swift)

Take a Reclack payment inside your own iOS app, and sign somebody in with a
wallet they already own.

The Swift sibling of [`@reclack/walletkit`](https://github.com/reclack/walletkit) and
[`reclack_walletkit`](https://github.com/reclack/walletkit-flutter), with the same contract behind all
three.

- **No key material, ever.** The wallet signs; this package carries the
  result. Nothing here reads, stores or asks for a seed phrase or a private
  key.
- **No secret key.** An app bundle is readable by anyone who downloads it, so
  a secret key passed to `Reclack` fails at construction.
- **No wallet SDK.** `WalletConnector` is a protocol with no implementation
  here, because an iOS app brings its own: WalletConnect, Coinbase, MetaMask's,
  or one you wrote. Shipping one would make this package an opinion about which.
- **A refresh token is single use.** The client is an actor, so two callers
  expiring together refresh once; a second exchange would present a spent
  token and the session family would be revoked.
- **Typed refusals.** Every failure is a `WalletKitError` with a reason, so a
  view switches on `needsSignIn` rather than matching message strings.

## Take a payment

Create the checkout on your server with your secret key and send the app its
reference. The app never needs a key for this.

```swift
let reclack = Reclack()

let open = reclack.checkout.launch(
    reference,
    options: LaunchOptions(
        onSuccess: { payment in /* move them along */ },
        onError: { message in show(message) },
        onClose: { dismiss() }
    )
)
```

`launch` opens the hosted checkout in an `SFSafariViewController` over your
app. Pass `mode: .external` to use Safari as its own task instead.

### Coming back

A phone has no iframe to listen to, so a launched checkout finishes the way a
web redirect does. Set the checkout's `redirect_url` to your own deep link,
and hand the url you receive to the checkout you opened:

```swift
// In your scene delegate or onOpenURL.
open.complete(url)

let outcome = await open.result
if outcome.isPaid {
    // outcome.transaction is the hash, where the return url carried one.
}
```

Anything the url does not say is read as cancelled rather than paid. A payer
who closes the tab must never look like money arriving.

> **`paid` is not settled.** It reports what one device believes, and a
> device is not where money settles. Move somebody along with it; release
> what they bought on the webhook.

### Creating a checkout from the app

For an app with no server of its own to call. Needs a publishable key, and
can set less than a server can.

```swift
let reclack = Reclack(publicKey: "pk_live_…")

let session = try await reclack.checkout.initialize(
    CheckoutParams(amount: "20.00", redirectUrl: "yourapp://pay/done")
)

reclack.checkout.launch(session.reference)
```

## Paying in your own screen

Where you would rather not hand the payer to a web page at all, run the
payment against a wallet you connected yourself. The runner does what the
hosted checkout does, in the same order and against the same contract.

```swift
let runner = PaymentRunner(connector: connector, client: reclack.client)

for try await step in runner.pay(
    checkout: try await reclack.checkout.read(reference),
    network: network,
    payer: address
) {
    switch step.stage {
    case .approving:          // the allowance a subscription needs
    case .signing:            // the payer is approving in their wallet
    case .submitted:          // step.txHash exists; not a payment yet
    case .settled:            // Reclack says the chain agrees
    default: break
    }
}
```

The approval is bounded by what the merchant quoted, never unlimited: a
contract bug or a stolen key then costs what somebody agreed to rather than
the wallet.

## Install

```swift
.package(url: "https://github.com/reclack/walletkit-swift", from: "0.1.0")
```

Or pin a branch or a commit, for a fix that is merged but not tagged:

```swift
.package(url: "https://github.com/reclack/walletkit-swift", branch: "master")
.package(url: "https://github.com/reclack/walletkit-swift", revision: "abc1234")
```

In Xcode: **File → Add Package Dependencies**, then paste the repository
url.

## Use

```swift
let kit = ReclackWalletKit(
    baseURL: URL(string: "https://api.reclack.com")!,
    connector: MyWalletConnector()   // your WalletConnect, Coinbase, or other SDK
)

// Cold start: a stored token is not a live session, so ask.
let existing = try await kit.restore()

// Sign in: connect, challenge, sign, verify.
let result = try await kit.connectAndSignIn()

// Everything else.
let snapshot = try await kit.client.me()
try await kit.signOut()
```

The message is signed exactly as Reclack minted it and echoed back
unchanged. Rebuilding it on the client will be refused: Reclack compares it
against its own copy, down to the timestamp.

## Connecting a wallet

Bring your own wallet SDK, conform it to `WalletConnector`, and the connect
surface comes with it:

```swift
let result = await connector.open(
    ConnectRequest(
        family: .evm,
        chainId: 8453,
        intent: [.address, .balance],
        assets: [ConnectAsset(chainId: 8453, token: usdc, decimals: 6, symbol: "USDC")]
    ),
    onConnect: { result in address = result.address },
    onCancel: { dismiss() },
    onError: { message in show(message) }
)
```

Closing the sheet is `onCancel`, not `onError`. A screen that shows a red
banner because somebody changed their mind is a screen that nags.

`intent` takes a list because an address and a balance are not alternatives.
Asking for a balance needs an asset to be a balance of, which is why
`assets` carries the chain, the token and its decimals.

`result.balances` holds one entry per asset that answered. An asset whose
node would not answer is absent rather than zero: not knowing and holding
nothing are different facts, and a checkout that treats them alike tells
somebody they are broke.

There is no `variant`. A wallet picker on a phone is a sheet, so the choice
the browser package offers between inline and modal does not arise.

## Which wallet

The catalogue is public configuration, so a wallet that changes its scheme
does not need an app release, and the picker is drawn here rather than by a
connector SDK: a sheet that lists a wallet it cannot reach is worse than one
that lists fewer.

```swift
let wallets = await WalletCatalog(client: kit.client).fetch()
let chosen = await showWalletPicker(
    wallets: wallets,
    installed: installedWallets(wallets),
    family: .evm,
    theme: WalletKitTheme(mode: .system, brand: "#5B5BD6")
)
```

Five wallets and a door to the rest, installed ones first, each with its
artwork bundled: a picker that fetches sixty-eight images shows sixty-eight
grey squares on a slow connection. A wallet with a transport this build does
not have is drawn and disabled rather than hidden, and one that is not on the
phone sends somebody to the store instead of into a dead handshake.

In a SwiftUI app, present `WalletPicker` yourself and skip the presenter.
`WalletPickerModel` is the ordering and the filtering on their own, if you
would rather draw the sheet.

Detection is best effort. iOS answers only for schemes in
`LSApplicationQueriesSchemes`, so an undeclared wallet reads as not installed
and is offered anyway: one somebody holds that we failed to detect must still
be reachable.

The transports themselves live in
[`ReclackWalletKitConnectors`](../walletkit-swift-connectors), a package of
its own, so an app that brought its own wallet SDK links none of them.

## Where the session lives

`KeychainSessionStore` by default, as one generic-password item with
`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: a refresh token does not
leave the device and is not in a backup that could be restored elsewhere. Pass
your own `SessionStore` if your app already wraps the keychain.

## Reference

### `Reclack`

| Argument | Type | Default | What it does |
| --- | --- | --- | --- |
| `publicKey` | `String?` | none | Publishable key, for `checkout.initialize`. A secret key fails |
| `apiURL` | `URL` | `https://api.reclack.com` | A different deployment, such as a sandbox |
| `checkoutOrigin` | `String` | `https://pay.reclack.com` | Where the hosted checkout is served |
| `appName` | `String?` | none | Sent as `Reclack-Client`, so your app is named in logs |
| `session` | `URLSession` | `.shared` | A session to share, for configuration you already have |

### `checkout`

| Method | Returns | What it does |
| --- | --- | --- |
| `initialize(_:)` | `CheckoutSession` | Creates a checkout with the publishable key |
| `read(_:)` | `Checkout` | Reads one your server created |
| `url(_:theme:)` | `URL` | Where the hosted page is |
| `redirect(_:theme:mode:)` | `Bool` | Opens it and forgets about it |
| `launch(_:options:)` | `LaunchedCheckout` | Opens it and tells you how it ended |

`launch` and `redirect` are `@MainActor`: they present a view controller.

### `CheckoutParams`

| Field | Type | What it does |
| --- | --- | --- |
| `priceId` | `String?` | The catalogue price to sell. Recurring prices start a subscription |
| `amount` | `String?` | What to charge with no price, as `"100.00"`. A `priceId` wins |
| `networks` | `[String]?` | The chains to offer, the first leading |
| `customer` | `[String: String]?` | What you know about the payer. Shown, never trusted as identity |
| `redirectUrl` | `String?` | Your deep link, which is how a launched checkout comes back |
| `feePayer` | `String?` | Who bears the fees. The merchant by default |
| `expiresIn` | `Int?` | How long the page stays payable, in seconds |

### `LaunchOptions`

| Field | Type | Default | What it does |
| --- | --- | --- | --- |
| `mode` | `CheckoutLaunchMode` | `.inApp` | A tab over your app, or Safari |
| `theme` | `WalletKitTheme?` | none | How the page looks. Merchant branding wins |
| `onReady` | `((String) -> Void)?` | none | The page is open |
| `onSuccess` | `((CheckoutOutcome) -> Void)?` | none | Paid, as far as this device knows |
| `onError` | `((String) -> Void)?` | none | A message a person can read |
| `onClose` | `(() -> Void)?` | none | They closed it, or came back without paying |

### `LaunchedCheckout`

| Member | Type | What it does |
| --- | --- | --- |
| `reference` | `String` | The checkout this opened |
| `url` | `URL` | The page that was opened |
| `result` | `async CheckoutOutcome` | Resolves when it finishes, one way or another |
| `isDone` | `Bool` | Whether it already finished |
| `complete(_:)` | `Void` | Reads the deep link it came back to |
| `close()` | `Void` | Gives up, for a web view you dismissed |

`CheckoutOutcome` carries `status` (`.paid`, `.cancelled`, `.failed`),
`reference`, `transaction` and `message`, with `isPaid` for the common check.

### `ConnectRequest`

| Field | Type | Default | What it does |
| --- | --- | --- | --- |
| `family` | `ChainFamily` | `.evm` | Which wallets to offer |
| `chainId` | `Int?` | none | Require this chain, switching the wallet if needed |
| `intent` | `[ConnectIntent]` | `[.address]` | What to return |
| `assets` | `[ConnectAsset]` | `[]` | What to read a balance of |

`ConnectAsset` takes `chainId`, `token`, `decimals`, `family` and `symbol`.

There is no `variant` and no `keepAlive`. A wallet picker on a phone is
always a sheet, and a connection stays open until you disconnect it.

### `connector.open`

| Argument | Called with |
| --- | --- |
| `request` | The `ConnectRequest` above |
| `onConnect` | `ConnectResult`: address, chainId, connector, family, balances |
| `onCancel` | nothing, the person closed the sheet |
| `onError` | a message a person can read |

Balances come back as decimal text, because no Swift integer holds a
uint256.

### `WalletKitTheme`

| Field | Type | Default | What it does |
| --- | --- | --- | --- |
| `mode` | `ThemeMode` | `.system` | `.light`, `.dark`, or the phone's setting |
| `brand` | `String?` | Reclack's | Worn by the primary action, as `#rrggbb` |
| `radius` | `Double?` | none | The corner radius surfaces use |
| `fontFamily` | `String?` | inherited | The type family |

Colours must be `#rrggbb`. Anything else is ignored and the default stands,
so a value from an API response can never end up inside a style.

### `PaymentRunner`

| Argument | Type | Default | What it does |
| --- | --- | --- | --- |
| `connector` | `WalletConnector` | required | The wallet that signs |
| `client` | `ReclackClient` | required | Where the hash is confirmed |
| `planner` | `PaymentPlanner` | its own | The calldata builder, for a test |
| `poll` | `Duration` | 3s | How often to ask whether it settled |
| `deadline` | `Duration` | 3m | How long to keep asking |

`pay()` yields `PaymentProgress` with a `stage` of `.checking`,
`.approving`, `.waitingForApproval`, `.signing`, `.submitted`,
`.confirming` or `.settled`.

### `WalletConnector`

Four members are required: `address`, `chainId`, `name`, `connect()`,
`disconnect()` and `signPersonalMessage(_:)`. Three have defaults that
report they are unavailable, so a connector that only signs in compiles
unchanged: `sendTransaction(to:data:value:)`, `receipt(_:)` and
`ethCall(to:data:)`. Paying needs the first two; a balance needs the third.

### `WalletKitError`

Every failure. `reason` is one of `challengeExpired`, `signatureInvalid`,
`walletLinkedElsewhere`, `sessionReplayed`, `sessionRevoked`,
`sessionExpired`, `notSignedIn`, `walletRejected`, `walletNotConnected`,
`wrongChain`, `contractMissing`, `rateLimited`, `invalidRequest`,
`unavailable` or `unknown`. `needsSignIn` covers the four that only signing
in again fixes.

## What it does not do

No swaps, and no key material. A signature proves who somebody is or
authorizes one charge on terms Reclack quoted; nothing here can move funds
on its own.

## Develop

```sh
swift build
swift test
```

Tests run against a stubbed `URLProtocol`, so they need neither a server nor a
wallet. They build on macOS as well as iOS, which is why nothing in the target
imports UIKit.
