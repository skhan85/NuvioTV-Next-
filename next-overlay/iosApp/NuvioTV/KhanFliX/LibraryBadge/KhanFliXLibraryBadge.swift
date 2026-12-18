import Combine
import SharedCore
import SwiftUI

/// KhanFliX: the "In Library" badge, after Nuvio Arc 1.2.0-arc.6.1. A small bookmark in the top
/// leading corner of a poster whose title is saved in the library, so a catalog, search or
/// Discover grid shows at a glance what is already saved. The watched tick keeps the top
/// trailing corner, so the two never overlap.
///
/// One store for the whole app watches `LibraryRepository.shared.uiState` and keeps the saved ids
/// as a set. It publishes only when that set changes, so scrolling a row costs a set lookup per
/// card and nothing more.
@MainActor
final class KhanFliXLibraryBadgeStore: ObservableObject {
    static let shared = KhanFliXLibraryBadgeStore()

    @Published private(set) var savedIds: Set<String> = []
    private var watcher: FlowWatcher?

    private var started = false

    private init() {
        startIfNeeded()
    }

    /// Defer Kotlin repository load & FlowWatcher subscription off SwiftUI's synchronous body
    /// evaluation pass (`PosterCard.body`), so reading `savedIds` on first paint never blocks
    /// `SwiftUI::Update::dispatchActions`.
    func startIfNeeded() {
        guard !started else { return }
        started = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            LibraryRepository.shared.ensureLoaded()
            self.watcher = FlowWatcherKt.watch(LibraryRepository.shared.uiState) { [weak self] emitted in
                guard let self, let state = emitted as? LibraryUiState else { return }
                let ids = Set(state.items.map { $0.id })
                if ids != self.savedIds {
                    self.savedIds = ids
                }
            }
        }
    }

    func isSaved(_ id: String) -> Bool {
        savedIds.contains(id)
    }
}

/// The bookmark itself, styled like `PosterWatchBadgeView`'s tick. Decoration only: never
/// focusable, never hit-tested, hidden from VoiceOver.
struct KhanFliXLibraryBadgeView: View {
    let itemId: String
    @ObservedObject private var store = KhanFliXLibraryBadgeStore.shared

    var body: some View {
        if store.isSaved(itemId) {
            Image(systemName: "bookmark.fill")
                .font(Theme.Font.sectionTitle)
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.5), radius: 4)
                .padding(Theme.Spacing.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
