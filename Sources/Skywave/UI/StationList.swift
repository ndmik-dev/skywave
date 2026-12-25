import SwiftUI
import SkywaveKit

/// Favourites first, then the rest — until a query is typed, which flattens the
/// list to whatever matches.
struct StationList: View {
    @Bindable var state: AppState

    @State private var query = ""
    /// Nil until the arrow keys are used: a highlight nobody asked for reads as
    /// a claim about the station, and the panel already has one of those.
    @State private var selection: Int?
    /// The row under the pointer. Mutually exclusive with `selection` — whichever
    /// input was used last owns the highlight, so there is never more than one.
    @State private var hovered: String?
    /// Arrow keys scroll the list, which drags rows under a pointer that never
    /// moved. Hover is ignored briefly afterwards so that does not steal the
    /// highlight back.
    @State private var lastKeyPress = Date.distantPast
    @FocusState private var searchFocused: Bool

    private static let rowHeight: CGFloat = 30
    private static let maxHeight: CGFloat = 380

    /// Matches everything a row can show, plus the city, which is searchable
    /// even though it is no longer displayed.
    private var matches: [Station] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return state.stations.filter { station in
            let playing = state.onAir[station.id]
            // The id too: it carries the network for stations whose display
            // name does not, so "soma" still finds both SomaFM channels.
            return [station.name, station.id, station.city, playing?.show, playing?.track]
                .compactMap { $0 }
                .contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var favourites: [Station] { state.stations.filter(state.isFavourite) }
    private var others: [Station] { state.stations.filter { !state.isFavourite($0) } }

    /// The list in the order it is drawn, which is what the arrow keys walk.
    /// Built from the same two groups the body renders, so the two cannot drift.
    private var visible: [Station] {
        isSearching ? matches : favourites + others
    }

    private var height: CGFloat {
        // Group titles and the divider between them are chrome the rows do not
        // account for; without them a short catalog clips its last row.
        let chrome: CGFloat = isSearching ? 0 : 53
        let rows = CGFloat(max(visible.count, 1)) * Self.rowHeight
        return min(rows + chrome + 17, Self.maxHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            search
            Divider()
            rows
        }
        // Also on the container, not only on the text field: clicking a row
        // moves focus to that button, and handlers living on the field alone
        // stopped firing from then on. An ancestor still sees the key.
        .modifier(KeyNavigation(list: self))
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.tertiary)
                .font(.callout)
            TextField("Search stations, cities or shows", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                // The field consumes arrows for its own insertion point, so it
                // needs the handlers too — the ancestor never sees those keys.
                .modifier(KeyNavigation(list: self))
                // While searching, the top match is the obvious target for
                // Enter, so the cursor is worth showing unasked.
                .onChange(of: query) { _, text in
                    hovered = nil
                    lastKeyPress = Date()
                    selection = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : 0
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        // Not `onAppear`: the panel's window is not key yet at that point, so
        // the focus request is dropped and the arrow keys stay dead until
        // something is clicked. A beat later the window will take it.
        .task {
            try? await Task.sleep(for: .milliseconds(120))
            searchFocused = true
        }
    }

    private var rows: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if visible.isEmpty {
                        Text("Nothing matches")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                    } else if isSearching {
                        rowGroup(visible)
                    } else {
                        GroupTitle("Favourites")
                        rowGroup(favourites)
                        if !others.isEmpty {
                            Divider().padding(.horizontal, 10).padding(.vertical, 4)
                            GroupTitle("All stations")
                            rowGroup(others)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            // A ScrollView reports an ideal height of zero, and MenuBarExtra sizes
            // its window to the ideal — without this the list collapses.
            .frame(height: height)
            .onChange(of: selection) { _, index in
                guard let index, visible.indices.contains(index) else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    scroller.scrollTo(visible[index].id, anchor: .center)
                }
            }
        }
    }

    private func rowGroup(_ stations: [Station]) -> some View {
        ForEach(stations) { station in
            StationRow(
                station: station,
                state: state,
                isSelected: isHighlighted(station),
                onHover: { entered in hover(station.id, entered: entered) }
            )
            .id(station.id)
        }
    }

    func isHighlighted(_ station: Station) -> Bool {
        if let index = selection, visible.indices.contains(index) {
            return visible[index].id == station.id
        }
        return hovered == station.id
    }

    /// The first press lands on the end the key points at: Down on the first
    /// row, Up on the last. It used to jump to whatever was playing, which read
    /// as the arrows skipping half the list.
    func move(_ delta: Int) {
        guard !visible.isEmpty else { return }
        lastKeyPress = Date()
        // The pointer gives up the highlight the moment a key is pressed.
        let start = selection ?? hovered.flatMap { id in visible.firstIndex { $0.id == id } }
        hovered = nil
        guard let start else {
            selection = delta > 0 ? 0 : visible.count - 1
            return
        }
        // Clamped, not wrapped: wrapping from the last row back to the first is
        // indistinguishable from the cursor vanishing.
        selection = min(max(start + delta, 0), visible.count - 1)
    }

    func hover(_ id: String, entered: Bool) {
        // Rows sliding under a still pointer are not the user reaching for them.
        guard Date().timeIntervalSince(lastKeyPress) > 0.3 else { return }
        if entered {
            hovered = id
            selection = nil
        } else if hovered == id {
            hovered = nil
        }
    }

    /// Plays whatever is highlighted, by either input.
    func playSelected() {
        let station = selection.flatMap { visible.indices.contains($0) ? visible[$0] : nil }
            ?? hovered.flatMap { id in visible.first { $0.id == id } }
        guard let station else { return }
        state.toggle(station)
        // Playing must not strand the keyboard: focus goes back to the field so
        // the next arrow press still works.
        searchFocused = true
    }

    func clearQuery() -> Bool {
        guard isSearching else { return false }
        query = ""
        selection = nil
        hovered = nil
        return true
    }
}

private struct StationRow: View {
    let station: Station
    @Bindable var state: AppState
    /// Highlighted by whichever input was used last. Solid red still means "this
    /// is playing"; grey means "this is what Enter would play".
    let isSelected: Bool
    let onHover: (Bool) -> Void

    private var isCurrent: Bool { state.isCurrent(station) }

    /// What the station's API says is on. Twelve stations have no API, and get
    /// no line rather than an invented one.
    private var show: String? {
        // A station that has been given up on says so instead — that is the one
        // thing worth knowing about it.
        if state.isUnreachable(station) { return "not responding" }
        guard let playing = state.onAir[station.id] else { return nil }
        if playing.isOffAir { return "off air" }
        return playing.show ?? playing.track
    }

    private var background: Color {
        if isSelected { return .primary.opacity(0.11) }
        return isCurrent ? Theme.signal.opacity(0.09) : .clear
    }

    private var accessibilityDescription: String {
        var parts = [station.name]
        if let show { parts.append(show) }
        if isCurrent, !state.isUnreachable(station) { parts.append(state.isPaused ? "paused" : "playing") }
        if state.isFavourite(station) { parts.append("favourite") }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button {
            state.toggle(station)
        } label: {
            HStack(spacing: 9) {
                Group {
                    if isCurrent, !state.isUnreachable(station) {
                        Image(systemName: state.isPaused ? "pause.fill" : "waveform")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.signal)
                    } else {
                        StatusDot(playing: state.onAir[station.id], unreachable: state.isUnreachable(station))
                    }
                }.frame(width: 13)
                Text(station.name)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                    .fixedSize()
                Spacer(minLength: 8)
                Group {
                    Text(isCurrent && !state.isUnreachable(station) ? station.city : (show ?? station.city))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(minHeight: 30)
            .contentShape(.rect)
            .background(background, in: .rect(cornerRadius: 6))
            .overlay {
                if isSelected, isCurrent {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.primary.opacity(0.55), lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .help(show ?? station.city)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .onHover(perform: onHover)
        .contextMenu {
            Button(state.isFavourite(station) ? "Remove from favourites" : "Add to favourites") {
                state.toggleFavourite(station)
            }
        }
    }
}

private struct GroupTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 6)
            .padding(.top, 2)
            .padding(.bottom, 5)
    }
}

/// The arrow/Enter/Escape bindings, applied both to the search field and to the
/// list around it so focus moving between them never leaves the keyboard dead.
private struct KeyNavigation: ViewModifier {
    let list: StationList

    func body(content: Content) -> some View {
        content
            .onKeyPress(.upArrow) { list.move(-1); return .handled }
            .onKeyPress(.downArrow) { list.move(1); return .handled }
            .onKeyPress(.return) { list.playSelected(); return .handled }
            .onKeyPress(.escape) {
                // First Escape clears the query, a second closes the panel.
                list.clearQuery() ? .handled : .ignored
            }
    }
}
