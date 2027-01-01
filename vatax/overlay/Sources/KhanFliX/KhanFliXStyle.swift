import SwiftUI

// Fork: KhanFliX Style for KhanFliX NeXt (vatax base). The same navy, indigo and gold look as
// KhanFliX on iPhone and the earlier NeXt. On by default; Settings > Appearance turns it off.
// The switch is a local setting ("khanflix_style") that upstream's settings sync doesn't know,
// so it never reaches other Nuvio apps, and the synced accent theme is left untouched.
enum KhanFliXStyle {
    static let navy = Color(hex: 0xFF0B0B1B)
    static let indigo = Color(hex: 0xFF13132B)
    static let gold = Color(hex: 0xFFD6BA80)
    static let goldFocus = Color(hex: 0xFFE8D3A6)
    /// Folder tiles without a picture: the iPhone's indigo-to-navy face.
    static let tileGradient: [Color] = [Color(hex: 0xFF1F1D42), Color(hex: 0xFF13132B)]

    static let palette = ThemeColorPalette(
        secondary: Color(hex: 0xFFD6BA80),
        secondaryVariant: Color(hex: 0xFFB89A5E),
        onSecondary: Color(hex: 0xFF0F0D1D),
        onSecondaryVariant: Color(hex: 0xFF0F0D1D),
        focusRing: Color(hex: 0xFFE8D3A6),
        focusBackground: Color(hex: 0xFF2A2650),
        background: Color(hex: 0xFF0B0B1B),
        backgroundElevated: Color(hex: 0xFF13132B),
        backgroundCard: Color(hex: 0xFF1C1B3D),
        surface: Color(hex: 0xFF13132B),
        surfaceVariant: Color(hex: 0xFF1F1D42),
        panel: Color(hex: 0xFF13132B),
        field: Color(hex: 0xFF1C1B3D),
        menu: Color(hex: 0xFF13132B),
        modal: Color(hex: 0xFF13132B)
    )

    /// Screens shown before the settings store exists (profile picker, PIN pad).
    static var colors: NuvioColorScheme { NuvioColorScheme(palette: palette) }
}

/// Fork: a folder tile with no picture, in KhanFliX Style: the indigo gradient with the folder's
/// name large and centred, as on iPhone, instead of a folder icon.
struct KhanFliXFolderFace: View {
    let title: String
    let size: CGSize

    var body: some View {
        ZStack {
            LinearGradient(colors: KhanFliXStyle.tileGradient, startPoint: .top, endPoint: .bottom)
            Text(title)
                .font(.system(size: max(20, size.height * 0.13), weight: .bold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .padding(NuvioTheme.spacing.md)
                .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
        }
        .frame(width: size.width, height: size.height)
    }
}
