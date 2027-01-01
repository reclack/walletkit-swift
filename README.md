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

Then pick the products you want. The kit carries no wallet SDK, so taking
`ReclackWalletKit` alone links none of them, and adding Coinbase does not also
link WalletConnect.

| Product | What it is | Behind it |
|---------|-----------|-----------|
| `ReclackWalletKit` | The kit: sessions, checkout, payments, the picker | Foundation only |
| `ReclackWalletKitCoinbase` | Coinbase Wallet, and the Base app | [wallet-mobile-sdk](https://github.com/MobileWalletProtocol/wallet-mobile-sdk) |
| `ReclackWalletKitWalletConnect` | MetaMask, Rainbow, Trust, and the rest of the relay | [reown-swift](https://github.com/reown-com/reown-swift) |
| `ReclackWalletKitPhantom` | Phantom, on Solana | Phantom's deep links, over [TweetNaCl](https://github.com/bitmark-inc/tweetnacl-swiftwrap) |

The three transport products are iOS only. They say so per dependency rather
than in the package's platform floor, so the kit keeps building and testing on
a Mac: what a transport does is open another app on a phone, which a Mac has
none of.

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

The transports themselves are separate products in this package, so an app
that brought its own wallet SDK links none of them. See below.

## The transports

### Coinbase

```swift
let connector = CoinbaseWalletConnector(
    callback: URL(string: "https://wallet.yourapp.com/connect/")!,
    chainId: 8453,
    rpcUrl: URL(string: "https://mainnet.base.org")
)

let kit = ReclackWalletKit(
    baseURL: URL(string: "https://api.reclack.com")!,
    connector: connector
)
let result = try await kit.connectAndSignIn()
```

Hand it the incoming link, from wherever your app receives one:

```swift
.onOpenURL { url in CoinbaseWalletConnector.complete(url) }
```

#### Two pieces of setup no package can do for you

1. **`cbwallet` in `LSApplicationQueriesSchemes`**, or `isInstalled` always
   answers false.
2. **A universal link your app owns**, passed as `callback`, served with an
   `apple-app-site-association` that claims its path. For Coinbase this is not
   optional: their callback is that link, not a scheme. A `cbwallet://` host
   with no association file opens their app to a screen that does nothing.

Coinbase ended WalletConnect support, which is why this exists at all. Their
Mobile Wallet Protocol is an encrypted envelope inside a structured payload,
and a client written from the shape of the problem rather than from theirs
opens their app to a blank screen. Theirs knows the format, so it writes it.

### WalletConnect

```swift
let connector = WalletConnectConnector(
    projectId: "…",                      // from a Reown account
    identity: identity,                  // how you appear in the prompt
    appGroup: "group.com.yourapp",       // see below, this one bites
    walletScheme: "metamask://",         // the wallet the person picked
    walletName: "MetaMask",
    chainId: 8453
)
```

`walletScheme` and `walletName` come from the kit's picker, so the connector is
built after the choice rather than before it:

```swift
let catalog = await WalletCatalog(client: client).fetch()

guard let wallet = await showWalletPicker(
    wallets: catalog,
    installed: installedWallets(catalog),
    from: viewController
) else { return }

let connector = WalletConnectConnector(
    projectId: projectId,
    identity: identity,
    appGroup: appGroup,
    walletScheme: wallet.scheme,
    walletName: wallet.name
)
```

No modal, deliberately. AppKit ships a wallet picker of its own, so choosing
MetaMask in the kit's sheet would open a second sheet to choose it again. This
takes the pairing the relay hands back and deep-links the chosen wallet with
it, which is all AppKit's sheet was doing after the tap. The browser package
carries the same note beside `showQrModal: false`.

#### Three pieces of setup, and the first will crash your app

1. **An App Group**, passed as `appGroup`, with the capability enabled on the
   App ID and the identifier in your entitlements. Their SDK calls
   `UserDefaults(suiteName:)` on it and `fatalError`s when that returns nil,
   and it keys the keychain on it too. A wrong one is not a warning.
2. **Every wallet's scheme in `LSApplicationQueriesSchemes`**, or the kit's
   picker reports nothing installed on a phone full of wallets.
3. **A `projectId`** from a Reown account. The relay refuses the socket
   without one.

#### What this library supplies so your app does not have to

Their SDK asks every app for two things it does not ship, and their own
examples answer with four dependencies. Both are in here instead:

* **The relay socket.** `WebSocketFactory` has no implementation in their
  package; their examples use Starscream. URLSession has carried web sockets
  since iOS 13, so `RelaySocketFactory` is built on that and the dependency
  buys nothing.
* **A `CryptoProvider`.** `Sign.configure(crypto:)` demands one, and in 2.4.x
  nothing on the dapp path calls it: their own `SignClientFactory` takes the
  parameter and never reads it. `keccak256` here is real and checked against
  published vectors anyway, because a trap that is never sprung is still a
  trap. `recoverPubKey` throws, and says why: Reclack's engine recovers the
  signer, which is where that check belongs. A client that verifies its own
  signature proves nothing.

The dependency is pinned to the minor, not `from`: their 2.x minors have moved
the dapp API more than once, and a wallet that stops connecting is not
something to find out about from a user.

### Phantom

```swift
let connector = PhantomWalletConnector(redirectScheme: "yourapp://phantom")
```

```swift
.onOpenURL { url in connector.complete(url) }
```

Not WalletConnect: Phantom never offered it, so a picker that assumes a relay
opens Phantom to a screen that does nothing. This speaks the protocol Phantom
publishes, which is a browser-style hand-off with an encrypted envelope each
way: the app makes an X25519 keypair, sends the public half in a link, and
Phantom answers with its own plus a payload sealed to the shared secret.

NaCl box, through TweetNaCl's own reference C. CryptoKit has the X25519 half
and not the XSalsa20-Poly1305 half, and hand-rolling that half for a payments
SDK is not a trade worth making.

A link for a request nobody is waiting on is dropped rather than acted on:
`complete(_:)` answers the request that opened it or nothing. An app that acts
on any link it is sent is an app anybody can drive.

Signing in works today. Paying does not: nothing in Reclack settles on Solana
yet, so `sendTransaction` throws `.unavailable` and says so.

Two pieces of setup:

1. **`phantom` in `LSApplicationQueriesSchemes`**, or the picker reports it
   missing on a phone that has it.
2. **A scheme your app handles**, passed as `redirectScheme`, with
   `complete(_:)` called from wherever links arrive.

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
wallet. The kit and the pure halves of the transports build and test on macOS,
which is why everything touching UIKit is behind `canImport`.

The transports' own tests need a simulator, because the SDKs they wrap are iOS
only:

```sh
xcodebuild -scheme ReclackWalletKit-Package \
  -destination 'platform=iOS Simulator,name=iPhone 16' test
```
