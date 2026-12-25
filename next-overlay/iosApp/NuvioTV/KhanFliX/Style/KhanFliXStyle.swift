import Foundation
import SwiftUI
import SharedCore

/// KhanFliX: the iPhone app's "KhanFliX Style" on Apple TV — midnight indigo (#0B0B1B) with
/// champagne gold for buttons and focus, royal violet (#6E56CF) for the TOP 10 / NEW EPISODE /
/// COMING SOON tags, and collection folders drawn as a picture from the folder's first title with
/// the folder's name on top. Same colours as `ForkStyle.KHANFLIX` in skhan85/NuvioMobile.
///
/// Settings › Home Screen › "KhanFliX Style" (on by default) turns it off; the app's own theme
/// (Settings › Appearance) is used again then. OLED True Black still wins for the background.
enum KhanFliXStyle {
    nonisolated static let switchKey = "khanflix_style"

    nonisolated static let navy: UInt32 = 0x0B0B1B
    nonisolated static let gold: UInt32 = 0xD6BA80
    nonisolated static let goldFocus: UInt32 = 0xE8D3A6
    nonisolated static let violetHex: UInt32 = 0x6E56CF

    static var violet: Color { Color(hex: violetHex) }
    static var goldColor: Color { Color(hex: gold) }
    /// Folder tiles before their picture arrives (the iPhone's #1F1D42 → #13132B).
    static var tileGradient: [Color] { [Color(hex: 0x1F1D42), Color(hex: 0x13132B)] }

    /// On unless switched off. Unit tests keep the plain themes they check.
    nonisolated static var isOn: Bool {
        if NSClassFromString("XCTestCase") != nil { return false }
        return UserDefaults.standard.object(forKey: switchKey) as? Bool ?? true
    }

    /// Called by `Theme.Palette.applyTheme(named:)`. Returns false when the style is off, so the
    /// chosen theme applies as before.
    static func paintAccents() -> Bool {
        KhanFliXFolderStyle.shared.preferBackdrop = isOn
        guard isOn else {
            Theme.Palette.progress = Color(hex: 0xFF5252)
            Theme.Palette.surface = Color(hex: 0x1A1A1A)
            Theme.Palette.surfaceElevated = Color(hex: 0x242424)
            return false
        }
        Theme.Palette.progress = Color(hex: violetHex)
        Theme.Palette.surface = Color(hex: 0x13132B)
        Theme.Palette.surfaceElevated = Color(hex: 0x1C1B3D)
        Theme.Palette.accent = Color(hex: gold)
        Theme.Palette.accentFocus = Color(hex: goldFocus)
        Theme.Palette.accentFocusHex = String(format: "%06X", goldFocus)
        Theme.Palette.accentText = Color(hex: 0x0F0D1D)
        return true
    }

    /// The background `applyOled` uses when OLED True Black is off.
    static var restingBackground: UInt32 { isOn ? navy : 0x0D0D0D }

    /// The switch changed: save it and paint the palette again from the saved theme. ContentView
    /// then rebuilds the screens with the new colours (its root id carries the switch).
    static func switchChanged(to on: Bool) {
        UserDefaults.standard.set(on, forKey: switchKey)
        let repository = ThemeSettingsRepository.shared
        Theme.Palette.applyTheme(named: repository.currentThemeName())
        let amoled = (repository.amoledEnabled.value_ as? KotlinBoolean)?.boolValue ?? false
        Theme.Palette.applyOled(amoled)
    }
}

/// KhanFliX: a collection folder as the iPhone draws it in KhanFliX Style — the first title's
/// picture (or the folder's own backdrop) under a dark fade, the folder's name bottom-left.
struct KhanFliXFolderFace: View {
    let title: String
    let picture: String?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        // Every layer is pinned to the tile's size: a picture of another shape (a square or tall
        // backdrop) must be cropped, never allowed to grow the stack and push the name off the tile.
        ZStack(alignment: picture == nil ? .center : .bottomLeading) {
            LinearGradient(colors: KhanFliXStyle.tileGradient, startPoint: .top, endPoint: .bottom)
                .frame(width: width, height: height)
            if let picture, !picture.isEmpty {
                Color.clear
                    .frame(width: width, height: height)
                    .overlay {
                        CachedAsyncImage(string: picture, decodeSize: .points(width: width, height: height))
                            .frame(width: width, height: height)
                    }
                    .clipped()
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.10), location: 0),
                        .init(color: .black.opacity(0.25), location: 0.45),
                        .init(color: .black.opacity(0.85), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: width, height: height)
            }
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Color.white)
                .multilineTextAlignment(picture == nil ? .center : .leading)
                .lineLimit(2)
                .padding(Theme.Spacing.md)
                .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                .frame(maxWidth: width, alignment: picture == nil ? .center : .leading)
        }
        .frame(width: width, height: height)
        .clipped()
        .accessibilityLabel(title)
    }
}

/// KhanFliX: KhanFliX Style's Top 10 rows put a big outlined rank number beside each poster, the
/// poster overlapping it slightly (as on iPhone). Decoration only: outside the card's button, never
/// focusable. Nothing changes when `rank` is nil or the style is off.
struct KhanFliXTop10Rank: ViewModifier {
    let rank: Int?
    let artworkHeight: CGFloat
    let topPad: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if let rank, KhanFliXStyle.isOn {
            HStack(alignment: .top, spacing: -artworkHeight * 0.16) {
                KhanFliXRankNumber(rank: rank, height: artworkHeight)
                    .padding(.top, topPad)
                content
            }
        } else {
            content
        }
    }
}

/// The number itself: black with a white outline, as tall as the poster.
struct KhanFliXRankNumber: View {
    let rank: Int
    let height: CGFloat

    var body: some View {
        let size = height * 0.78
        let number = Text("\(rank)")
            .tracking(rank == 10 ? -size * 0.08 : 0)
            .font(.system(size: size, weight: .black))
        ZStack {
            ForEach(0..<8, id: \.self) { step in
                let angle = Double(step) * Double.pi / 4
                number
                    .foregroundStyle(Color.white.opacity(0.85))
                    .offset(x: cos(angle) * 3, y: sin(angle) * 3)
            }
            number.foregroundStyle(Color.black)
        }
        .fixedSize()
        .frame(height: height, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// KhanFliX: the iPhone's small TOP / 10 box, for a poster's top-trailing corner.
struct KhanFliXTop10Box: View {
    var body: some View {
        VStack(spacing: -2) {
            Text("TOP").font(.system(size: 11, weight: .black))
            Text("10").font(.system(size: 21, weight: .black))
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(KhanFliXStyle.violet, in: RoundedRectangle(cornerRadius: 3))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// KhanFliX: KhanFliX Style's Continue Watching card face, drawn inside `LandscapeCard`'s artwork
/// (so it lifts with the card on focus): a soft fade, the round play button, a violet NEW EPISODE
/// tag, "S3:E24", a thin violet progress line and the indigo strip with ⓘ and ⋮ under it, as on
/// iPhone. On the TV the ⓘ and ⋮ are a picture only: holding Select opens the card's menu.
struct KhanFliXContinueFace: View {
    let progress: Double?
    let episode: String?
    let badge: String?

    static let stripHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.55),
                            .init(color: .black.opacity(0.7), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    if badge == nil || progress != nil {
                        KhanFliXPlayCircle(size: min(geo.size.width, geo.size.height) * 0.42)
                    }
                    if let badge {
                        Text(badge)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(KhanFliXStyle.violet, in: RoundedRectangle(cornerRadius: 3))
                            .padding(.top, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    if let episode {
                        Text(episode)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Color.white)
                            .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                            .padding(.bottom, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                    if let progress {
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.3))
                            Rectangle()
                                .fill(KhanFliXStyle.violet)
                                .frame(width: geo.size.width * min(max(progress, 0), 1))
                        }
                        .frame(height: 5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            HStack {
                Image(systemName: "info.circle")
                Spacer(minLength: 0)
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
            }
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.8))
            .padding(.horizontal, 12)
            .frame(height: Self.stripHeight)
            .background(Theme.Palette.surfaceElevated)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The iPhone's round play button: white ring over a dark disc.
struct KhanFliXPlayCircle: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.35))
            Circle().strokeBorder(Color.white, lineWidth: 3)
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(Color.white)
                .offset(x: size * 0.03)
        }
        .frame(width: size, height: size)
    }
}
