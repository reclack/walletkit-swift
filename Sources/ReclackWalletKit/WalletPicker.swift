#if canImport(SwiftUI)
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// The colours a row is drawn in, resolved once.
///
/// From the merchant's theme where they set one, from the app's own
/// otherwise: a picker that ignores the surrounding app is the thing that
/// makes an embedded sheet look embedded.
public struct WalletPalette: Sendable {
    public init(theme: WalletKitTheme = WalletKitTheme(), dark: Bool) {
        let isDark: Bool
        switch theme.mode {
        case .light: isDark = false
        case .dark: isDark = true
        // The app's own, which already followed the phone if it was set to.
        case .system: isDark = dark
        }

        surface = isDark ? Color(hex: "#15151A") : .white
        ink = isDark ? .white : Color(hex: "#0B0B10")
        muted = isDark ? Color(hex: "#9A9AA6") : Color(hex: "#6B6B78")
        brand = theme.validBrand.map(Color.init(hex:)) ?? .accentColor
        radius = theme.radius ?? 18
        font = theme.fontFamily
    }

    public let surface: Color
    public let ink: Color
    public let muted: Color
    public let brand: Color
    public let radius: Double
    public let font: String?
}

extension Color {
    /// `#rrggbb` only. Every caller has already validated the string, and an
    /// unparsed one lands on black rather than throwing inside a view body.
    init(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt64(digits, radix: 16) ?? 0
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Asks which wallet, in your app's own colours.
///
/// Ours rather than a connector SDK's sheet, for the reason the browser
/// package draws its own: a picker that lists a wallet it cannot reach is
/// worse than one that lists fewer. Every row here has a transport behind it
/// or says plainly that it has not.
public struct WalletPicker: View {
    public init(
        model: WalletPickerModel,
        theme: WalletKitTheme = WalletKitTheme(),
        title: String = "Choose a wallet",
        onChoose: @escaping (CatalogWallet) -> Void,
        onClose: @escaping () -> Void = {}
    ) {
        self.model = model
        self.theme = theme
        self.title = title
        self.onChoose = onChoose
        self.onClose = onClose
    }

    let model: WalletPickerModel
    let theme: WalletKitTheme
    let title: String
    let onChoose: (CatalogWallet) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @State private var showingAll = false

    private var palette: WalletPalette {
        WalletPalette(theme: theme, dark: colorScheme == .dark)
    }

    public var body: some View {
        let palette = palette

        VStack(spacing: 0) {
            Capsule()
                .fill(palette.muted.opacity(0.35))
                .frame(width: 40, height: 4)
                .padding(.top, 10)
                .padding(.bottom, 12)

            HStack {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.ink)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)

            ForEach(model.top) { wallet in
                WalletRow(
                    wallet: wallet,
                    isInstalled: model.isInstalled(wallet),
                    palette: palette,
                    action: { tap(wallet) }
                )
            }

            if model.rest > 0 {
                SearchDoor(count: model.rest, palette: palette) {
                    showingAll = true
                }
            }

            Spacer(minLength: 8)
        }
        .frame(maxWidth: .infinity)
        .background(palette.surface)
        .sheet(isPresented: $showingAll) {
            AllWallets(model: model, palette: palette) { wallet in
                showingAll = false
                tap(wallet)
            }
        }
    }

    private func tap(_ wallet: CatalogWallet) {
        switch model.choice(for: wallet) {
        case .connect(let chosen): onChoose(chosen)
        case .install(let url): openURL(url)
        case .none: break
        }
    }
}

/// One wallet in the short list.
struct WalletRow: View {
    let wallet: CatalogWallet
    let isInstalled: Bool
    let palette: WalletPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                WalletMark(
                    wallet: wallet,
                    palette: palette,
                    isInstalled: isInstalled && wallet.reachable
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(wallet.name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                    // Nothing under the name: the check on the mark says
                    // installed in no room at all, and a column of "Get it"
                    // under every other name is noise that says nothing.
                    if !wallet.reachable {
                        Text("Not supported here yet")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.muted)
                    }
                }
                Spacer()
                // No trailing glyph: the row is the tap target, the check
                // says installed, and a chevron on every line is furniture.
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A wallet this build cannot reach is shown and disabled rather than
        // hidden: somebody looking for it should learn it is coming, not
        // think we never heard of it.
        .opacity(wallet.reachable ? 1 : 0.45)
        .disabled(!wallet.reachable)
    }
}

/// The row that opens the rest, counted so nobody has to guess how many.
struct SearchDoor: View {
    let count: Int
    let palette: WalletPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16))
                    .foregroundStyle(palette.muted)
                Text("Search wallet")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.ink)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.muted)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: palette.radius)
                    .fill(palette.muted.opacity(0.10))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }
}

/// Every wallet, as a grid, filtered as you type.
///
/// A grid rather than a list because sixty-eight rows is a directory and a
/// grid of marks is a page somebody can scan: the logo is what people
/// recognise, and four to a row puts twenty on screen instead of six.
struct AllWallets: View {
    let model: WalletPickerModel
    let palette: WalletPalette
    let onChoose: (CatalogWallet) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var query = ""

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 8), count: 4
    )

    var body: some View {
        let shown = model.matching(query)

        VStack(spacing: 0) {
            // Back to the five, and out altogether: a sheet two deep needs
            // both, or the way out of the second is to guess.
            HStack {
                BarButton(icon: "chevron.left", label: "Back", palette: palette) {
                    dismiss()
                }
                Spacer()
                Text("All wallets")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.ink)
                Spacer()
                BarButton(icon: "xmark", label: "Close", palette: palette) {
                    dismiss()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().overlay(palette.muted.opacity(0.16))

            SearchField(query: $query, palette: palette)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

            if shown.isEmpty {
                Text("No wallet matches \"\(query)\".")
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.muted)
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 32)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(shown) { wallet in
                            WalletTile(
                                wallet: wallet,
                                isInstalled: model.isInstalled(wallet),
                                palette: palette,
                                action: { tap(wallet) }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
        }
        .background(palette.surface)
    }

    private func tap(_ wallet: CatalogWallet) {
        switch model.choice(for: wallet) {
        case .connect(let chosen): onChoose(chosen)
        case .install(let url): openURL(url)
        case .none: break
        }
    }
}

/// One wallet in the grid: its mark, and its name under it.
struct WalletTile: View {
    let wallet: CatalogWallet
    let isInstalled: Bool
    let palette: WalletPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                WalletMark(
                    wallet: wallet,
                    palette: palette,
                    isInstalled: isInstalled && wallet.reachable,
                    size: 56,
                    radius: 16
                )
                Text(wallet.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(wallet.reachable ? 1 : 0.45)
        .disabled(!wallet.reachable)
    }
}

/// A round button in the sheet's own bar.
struct BarButton: View {
    let icon: String
    let label: String
    let palette: WalletPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.ink)
                .frame(width: 34, height: 34)
                .background(Circle().fill(palette.muted.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The filter, in the picker's own colours rather than the form field the
/// host app happens to have themed.
struct SearchField: View {
    @Binding var query: String
    let palette: WalletPalette

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16))
                .foregroundStyle(palette.muted)
            TextField("Search wallets", text: $query)
                .font(.system(size: 15))
                .foregroundStyle(palette.ink)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                #endif
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: palette.radius)
                .fill(palette.muted.opacity(0.10))
        )
    }
}

/// The wallet's artwork, with a check on the corner where it is installed.
struct WalletMark: View {
    let wallet: CatalogWallet
    let palette: WalletPalette
    var isInstalled = false
    var size: Double = 40
    var radius: Double = 12

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            artwork
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(palette.muted.opacity(0.12))
                )
                .clipShape(RoundedRectangle(cornerRadius: radius))

            if isInstalled { InstalledBadge(palette: palette) }
        }
        .frame(width: size + 4, height: size + 4, alignment: .topLeading)
    }

    @ViewBuilder private var artwork: some View {
        if let image = logo {
            image.resizable().scaledToFill()
        } else {
            // A wallet with no artwork, or a file that would not decode,
            // keeps its place in the grid as a monogram.
            Text(wallet.name.prefix(1).uppercased())
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(palette.ink)
                .frame(width: size, height: size)
        }
    }

    private var logo: Image? {
        guard let data = walletLogoData(wallet.id) else { return nil }
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        return Image(uiImage: image)
        #elseif canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        return Image(nsImage: image)
        #else
        return nil
        #endif
    }
}

/// A check on the corner of the mark: this wallet is already on the phone.
///
/// A badge rather than a word, because the row has a name to show and the
/// fact fits in seventeen points.
struct InstalledBadge: View {
    let palette: WalletPalette

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(Circle().fill(Color(hex: "#2ECC71")))
            // A ring in the sheet's own colour, so the badge reads as
            // separate from whatever artwork it lands on.
            .overlay(Circle().strokeBorder(palette.surface, lineWidth: 2))
            .accessibilityLabel("Installed")
    }
}
#endif
