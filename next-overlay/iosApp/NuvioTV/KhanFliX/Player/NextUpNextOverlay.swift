import SwiftUI

/// Siri Remote-focusable "Up Next" corner card shown during the last 45 seconds or credits marker,
/// plus an optional Skip Intro/Credits action.
struct NextUpNextOverlay: View {
    let episodeTitle: String
    let subtitle: String
    let countdownSeconds: Int
    var totalSeconds: Int = 10
    let onPlayNext: () -> Void
    let onDismiss: () -> Void

    private var progress: CGFloat {
        guard totalSeconds > 0 else { return 0 }
        return min(1, max(0, CGFloat(countdownSeconds) / CGFloat(totalSeconds)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("UP NEXT IN \(max(0, countdownSeconds))S")
                .font(.caption.weight(.bold))
                .foregroundStyle(.yellow)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule()
                        .fill(Color.yellow)
                        .frame(width: geo.size.width * progress)
                        .animation(.linear(duration: 0.9), value: countdownSeconds)
                }
            }
            .frame(height: 4)
            Text(episodeTitle)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(2)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
            HStack(spacing: 12) {
                Button("Play Now", action: onPlayNext)
                    .buttonStyle(.borderedProminent)
                Button("Dismiss", action: onDismiss)
                    .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .frame(maxWidth: 360, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(radius: 14)
    }
}
