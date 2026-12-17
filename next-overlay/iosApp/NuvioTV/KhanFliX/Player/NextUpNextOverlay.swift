import SwiftUI

/// Siri Remote-focusable "Up Next" corner card shown during the last 45 seconds or credits marker,
/// plus an optional Skip Intro/Credits action.
struct NextUpNextOverlay: View {
    let episodeTitle: String
    let subtitle: String
    let countdownSeconds: Int
    let onPlayNext: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("UP NEXT IN \(max(0, countdownSeconds))S")
                .font(.caption.weight(.bold))
                .foregroundStyle(.yellow)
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
        .shadow(radius: 14)
    }
}
