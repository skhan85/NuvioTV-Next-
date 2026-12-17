import Combine
import SharedCore
import SwiftUI

// KhanFliX NeXt: release calendar (fork overlay, copied into the source tree by the NeXt build).
//
// The screen lists every episode of the shows the user follows (watch progress plus Library) from
// a week back to a month ahead: "Just aired" first, then today and the days ahead. Data comes from
// `KhanFliXCalendarRepository` (shared Kotlin). The screen is reached from the last card of
// Home's Upcoming row (`KhanFliXCalendarEntryCard`), which also shows how many new episodes
// aired in the last couple of days.

/// Navigation value for the calendar screen, pushed on Home's stack.
struct KhanFliXCalendarRoute: Hashable {}

/// One observer of the shared calendar state for the whole app, so the Home card and the screen
/// read the same pass.
@MainActor
final class KhanFliXCalendarModel: ObservableObject {
    static let shared = KhanFliXCalendarModel()

    @Published private(set) var justAired: [KhanFliXCalendarDay] = []
    @Published private(set) var upcoming: [KhanFliXCalendarDay] = []
    @Published private(set) var newEpisodeCount = 0
    @Published private(set) var newestBackdrop: String?
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false

    private var watcher: FlowWatcher?

    private init() {}

    /// `deferred`: the Home card's ask, which waits ten seconds so Home settles first.
    func load(deferred: Bool = false, force: Bool = false) {
        if watcher == nil {
            watcher = FlowWatcherKt.watch(KhanFliXCalendarRepository.shared.uiState) { [weak self] emitted in
                guard let self, let state = emitted as? KhanFliXCalendarUiState else { return }
                self.apply(state)
            }
        }
        KhanFliXCalendarRepository.shared.load(force: force, delayMs: deferred ? 10_000 : 0)
    }

    private func apply(_ state: KhanFliXCalendarUiState) {
        if justAired != state.justAired { justAired = state.justAired }
        if upcoming != state.upcoming { upcoming = state.upcoming }
        let count = Int(state.newEpisodeCount)
        if newEpisodeCount != count { newEpisodeCount = count }
        if newestBackdrop != state.newestBackdrop { newestBackdrop = state.newestBackdrop }
        if isLoading != state.isLoading { isLoading = state.isLoading }
        if hasLoaded != state.hasLoaded { hasLoaded = state.hasLoaded }
    }

    var isEmpty: Bool { justAired.isEmpty && upcoming.isEmpty }
}

struct KhanFliXCalendarView: View {
    @ObservedObject private var model = KhanFliXCalendarModel.shared
    @State private var selectedFilter: KhanFliXCalendarFilter = .all

    private func filteredDays(_ days: [KhanFliXCalendarDay]) -> [KhanFliXCalendarDay] {
        days.compactMap { day in
            let filtered = KhanFliXCalendarRulesKt.filterCalendarItems(
                items: day.items,
                filter: selectedFilter,
                watchlistShowIds: []
            )
            guard !filtered.isEmpty else { return nil }
            return KhanFliXCalendarDay(
                airDateIso: day.airDateIso,
                daysFromToday: day.daysFromToday,
                items: filtered
            )
        }
    }

    var body: some View {
        let justAired = filteredDays(model.justAired)
        let upcoming = filteredDays(model.upcoming)
        ZStack {
            Theme.Palette.background.ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.sectionGap) {
                        header(proxy: proxy, hasUpcoming: !upcoming.isEmpty)

                        if justAired.isEmpty && upcoming.isEmpty {
                            emptyState
                        } else {
                            if !justAired.isEmpty {
                                groupHeading(String(localized: "Just aired"))
                                ForEach(justAired, id: \.airDateIso) { day in
                                    KhanFliXCalendarDayRow(day: day)
                                        .id(day.airDateIso)
                                }
                            }
                            if !upcoming.isEmpty {
                                groupHeading(String(localized: "Coming up"))
                                    .id("upcoming-anchor")
                                ForEach(upcoming, id: \.airDateIso) { day in
                                    KhanFliXCalendarDayRow(day: day)
                                        .id(day.airDateIso)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.screen)
                    .padding(.vertical, Theme.Spacing.xl)
                }
            }
        }
        .onAppear { model.load() }
    }

    private func header(proxy: ScrollViewProxy, hasUpcoming: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.md) {
                Text("Release Calendar")
                    .font(Theme.Font.screenTitle)
                    .foregroundStyle(Theme.Palette.textPrimary)
                if model.isLoading {
                    ProgressView()
                }
                Spacer()
                if hasUpcoming {
                    Button("Today") {
                        withAnimation { proxy.scrollTo("upcoming-anchor", anchor: .top) }
                    }
                    .buttonStyle(.bordered)
                }
            }
            HStack(spacing: Theme.Spacing.sm) {
                ForEach([KhanFliXCalendarFilter.all, .watchlistOnly, .premieres], id: \.name) { f in
                    Button(f.label) { selectedFilter = f }
                        .buttonStyle(.borderedProminent)
                        .tint(selectedFilter == f ? Theme.Palette.accent : Color.white.opacity(0.15))
                }
            }
        }
    }

    private func groupHeading(_ title: String) -> some View {
        Text(title.uppercased())
            .font(Theme.Font.metaStrong)
            .foregroundStyle(Theme.Palette.textSecondary)
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.hasLoaded {
            HStack(spacing: Theme.Spacing.md) {
                ProgressView()
                Text("Looking up your shows")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
        } else {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Nothing on the calendar")
                    .font(Theme.Font.sectionTitle)
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text("Shows you watch or save to your Library appear here when an episode airs within the next month.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            // Something focusable, so the screen is never a focus dead end.
            Button("Check again") { model.load(force: true) }
        }
    }
}

/// One day: a heading and a sideways row of episode cards.
struct KhanFliXCalendarDayRow: View {
    let day: KhanFliXCalendarDay
    @FocusState private var focusedKey: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text(KhanFliXCalendarFormat.dayTitle(day))
                .font(Theme.Font.sectionTitle)
                .foregroundStyle(Theme.Palette.textPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Theme.Spacing.rowGap) {
                    ForEach(day.items, id: \.key) { item in
                        NavigationLink(value: TitleRoute(preview: item.toMetaPreview())) {
                            LandscapeCard(
                                title: item.showTitle,
                                imageURL: item.imageUrl,
                                subtitle: KhanFliXCalendarFormat.caption(item),
                                overlayLeading: item.episodeLabel,
                                overlayTrailing: KhanFliXCalendarFormat.pill(item)
                            )
                        }
                        .cardFocusButtonStyle()
                        .posterButtonShape()
                        .focused($focusedKey, equals: item.key)
                        .zIndex(focusedKey == item.key ? 1 : 0)
                    }
                }
                .padding(.vertical, Theme.Spacing.lg)
            }
            .scrollClipDisabled()
        }
        .focusSection()
    }
}

/// Card for the end of Home's Upcoming row: opens the calendar and shows how many new episodes
/// aired in the last couple of days.
struct KhanFliXCalendarEntryCard: View {
    static let focusKey = "khanflix-calendar-entry"

    @ObservedObject private var model = KhanFliXCalendarModel.shared

    var body: some View {
        LandscapeCard(
            title: String(localized: "Release Calendar"),
            imageURL: model.newestBackdrop,
            subtitle: subtitle,
            overlayLeading: String(localized: "CALENDAR"),
            overlayTrailing: model.newEpisodeCount > 0 ? String(localized: "\(model.newEpisodeCount) NEW") : nil
        )
        .onAppear { model.load(deferred: true) }
    }

    private var subtitle: String {
        switch model.newEpisodeCount {
        case 0: return String(localized: "Every episode this month")
        case 1: return String(localized: "1 new episode")
        default: return String(localized: "\(model.newEpisodeCount) new episodes")
        }
    }
}

enum KhanFliXCalendarFormat {
    private static let isoParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// "Today", "Tomorrow", "Yesterday", otherwise "Friday, Dec 18".
    static func dayTitle(_ day: KhanFliXCalendarDay) -> String {
        switch Int(day.daysFromToday) {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case -1: return String(localized: "Yesterday")
        default:
            guard let date = isoParser.date(from: day.airDateIso) else { return day.airDateIso }
            return date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
    }

    /// The episode's own title for a single episode, otherwise how many dropped that day.
    static func caption(_ item: KhanFliXCalendarItem) -> String? {
        if item.episodeCount > 1 { return String(localized: "\(Int(item.episodeCount)) episodes") }
        return item.episodeTitle
    }

    static func pill(_ item: KhanFliXCalendarItem) -> String? {
        if item.daysFromToday == 0 { return String(localized: "TODAY") }
        if item.isNew { return String(localized: "NEW") }
        return nil
    }
}
