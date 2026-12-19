import AppKit
import SkywaveKit
import SwiftUI

/// Everything kept so far, newest first. Clips live as ordinary audio files in
/// `~/Music/Skywave` and can be previewed in place, revealed in Finder, or
/// deleted.
struct MomentsList: View {
    @Bindable var state: AppState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Keyboard cursor. Mutually exclusive with pointer hover so only one
    /// highlight exists at a time.
    @State private var selection: Int?
    @State private var hoveredID: String?
    /// Scrolling from arrow keys moves rows under a stationary pointer; ignore
    /// hover briefly afterwards so the pointer does not steal focus back.
    @State private var lastKeyPress = Date.distantPast
    /// Timestamp when the currently playing preview started, used to sweep the
    /// real waveform when Reduce Motion is off.
    @State private var playStartedAt: Date?
    @FocusState private var listFocused: Bool

    private static let rowHeight: CGFloat = 82
    private static let rowSpacing: CGFloat = 4
    private static let maxHeight: CGFloat = 360

    private var scrollHeight: CGFloat {
        let count = CGFloat(state.moments.count)
        let rows = count * Self.rowHeight + max(count - 1, 0) * Self.rowSpacing
        return min(rows + 12, Self.maxHeight)
    }

    private var summaryText: String {
        let count = state.moments.count
        let total = Int(state.moments.reduce(0) { $0 + max($1.duration, 0) }.rounded())
        guard total > 0 else { return "\(count) kept" }
        return "\(count) kept · \(Self.formatTotalDuration(total))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.moments.isEmpty {
                EmptyMomentsView()
            } else {
                utilityStrip
                Divider()
                    .opacity(0.6)
                momentRows
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(phases: .down) { press in
            handleKeyPress(press)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(80))
            listFocused = true
        }
        .onChange(of: state.playingMomentID) { _, newID in
            playStartedAt = newID == nil ? nil : Date()
        }
        .onChange(of: state.moments.count) { _, newCount in
            if newCount == 0 {
                selection = nil
                hoveredID = nil
            } else if let current = selection, current >= newCount {
                selection = newCount - 1
            }
        }
    }

    private var utilityStrip: some View {
        HStack(spacing: 8) {
            Text(summaryText)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            Spacer(minLength: 8)
            OpenFolderButton()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private var momentRows: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ForEach(Array(state.moments.enumerated()), id: \.element.id) { index, moment in
                        let isSelected = selection == index
                        let isHovered = hoveredID == moment.id
                        let isPlaying = state.playingMomentID == moment.id
                        let nextIsActive = index + 1 < state.moments.count && isRowVisuallyActive(index: index + 1)

                        VStack(spacing: 0) {
                            MomentRow(
                                moment: moment,
                                isPlaying: isPlaying,
                                isHovered: isHovered,
                                isKeyboardSelected: isSelected,
                                playStartedAt: isPlaying ? playStartedAt : nil,
                                onToggle: { state.toggleMoment(moment) },
                                onReveal: { state.reveal(moment) },
                                onDelete: { deleteMoment(moment) },
                                onHover: { entered in handleHover(moment.id, entered: entered) }
                            )
                            if index + 1 < state.moments.count {
                                Divider()
                                    .opacity(isHovered || isSelected || isPlaying || nextIsActive ? 0 : 0.45)
                                    .padding(.leading, 46)
                                    .padding(.trailing, 8)
                                    .padding(.top, 2)
                            }
                        }
                        .id(moment.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            // A ScrollView reports zero ideal height; MenuBarExtra needs an
            // explicit height or the list collapses.
            .frame(height: scrollHeight)
            .onChange(of: selection) { _, index in
                guard let index, state.moments.indices.contains(index) else { return }
                let targetID = state.moments[index].id
                if reduceMotion {
                    scroller.scrollTo(targetID, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.1)) {
                        scroller.scrollTo(targetID, anchor: .center)
                    }
                }
            }
        }
    }

    private func isRowVisuallyActive(index: Int) -> Bool {
        guard state.moments.indices.contains(index) else { return false }
        let moment = state.moments[index]
        return selection == index || hoveredID == moment.id || state.playingMomentID == moment.id
    }

    private func handleHover(_ id: String, entered: Bool) {
        guard Date().timeIntervalSince(lastKeyPress) > 0.3 else { return }
        if entered {
            hoveredID = id
            selection = nil
        } else if hoveredID == id {
            hoveredID = nil
        }
    }

    private func deleteMoment(_ moment: Moment) {
        let url = moment.url
        state.delete(moment)
        Task {
            await MomentEnvelopeStore.shared.invalidate(url: url)
        }
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        // Leave command shortcuts (⌘1, ⌘2, etc.) for PanelView.
        if press.modifiers.contains(.command) { return .ignored }
        guard !state.moments.isEmpty else { return .ignored }

        switch press.key {
        case .upArrow:
            moveSelection(-1)
            return .handled
        case .downArrow:
            moveSelection(1)
            return .handled
        case .return, .space:
            guard let target = selectedMoment() else { return .ignored }
            state.toggleMoment(target)
            return .handled
        case .escape:
            if state.playingMomentID != nil {
                state.stopMoment()
                return .handled
            }
            if selection != nil {
                selection = nil
                return .handled
            }
            return .ignored
        default:
            return .ignored
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !state.moments.isEmpty else { return }
        lastKeyPress = Date()
        let start = selection ?? hoveredID.flatMap { id in
            state.moments.firstIndex { $0.id == id }
        }
        hoveredID = nil
        guard let start else {
            selection = delta > 0 ? 0 : state.moments.count - 1
            return
        }
        selection = min(max(start + delta, 0), state.moments.count - 1)
    }

    private func selectedMoment() -> Moment? {
        if let selection, state.moments.indices.contains(selection) {
            return state.moments[selection]
        }
        if let hoveredID {
            return state.moments.first { $0.id == hoveredID }
        }
        return nil
    }

    private static func formatTotalDuration(_ totalSeconds: Int) -> String {
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        if minutes < 60 {
            return seconds == 0 ? "\(minutes)m" : "\(minutes)m \(String(format: "%02d", seconds))s"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        return remMinutes == 0 ? "\(hours)h" : "\(hours)h \(remMinutes)m"
    }
}

private struct EmptyMomentsView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
                    in: .circle
                )
                .accessibilityHidden(true)

            VStack(spacing: 3) {
                Text("No moments kept yet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Press ⌥⌘M while listening to save a local clip.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
    }
}

private struct OpenFolderButton: View {
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button {
            NSWorkspace.shared.open(Moments.directory)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .font(.system(size: 10.5, weight: .medium))
                Text("Open folder")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(isHovered || isFocused ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(isHovered ? Color.primary.opacity(0.08) : .clear, in: .rect(cornerRadius: 5))
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .help("Open ~/Music/Skywave in Finder")
        .accessibilityLabel("Open saved moments folder in Finder")
        .onHover { isHovered = $0 }
    }
}

private struct MomentRow: View {
    let moment: Moment
    let isPlaying: Bool
    let isHovered: Bool
    let isKeyboardSelected: Bool
    let playStartedAt: Date?
    let onToggle: () -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void
    let onHover: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isPrimaryFocused: Bool

    private var isKeyboardFocused: Bool { isKeyboardSelected || isPrimaryFocused }
    private var primaryTitle: String { moment.title ?? moment.stationName }

    private var durationText: String {
        let total = Int(moment.duration.rounded())
        guard total > 0 else { return "" }
        if total <= 60 { return "\(total)s" }
        return "\(total / 60)m \(String(format: "%02d", total % 60))s"
    }

    private var subtitle: String {
        let when = Self.formatCapturedAt(moment.capturedAt)
        return moment.title == nil ? when : "\(moment.stationName) · \(when)"
    }

    private var accessibilityDescription: String {
        var parts = ["\(isPlaying ? "Stop" : "Play") \(primaryTitle)"]
        if moment.title != nil {
            parts.append(moment.stationName)
        }
        parts.append(Self.formatCapturedAt(moment.capturedAt))
        if !durationText.isEmpty {
            parts.append(durationText)
        }
        if isPlaying {
            parts.append("playing")
        }
        return parts.joined(separator: ", ")
    }

    private var surfaceFill: Color {
        if isPlaying {
            return Theme.signal.opacity(colorScheme == .dark ? 0.14 : 0.09)
        }
        if isHovered {
            return Color.primary.opacity(colorScheme == .dark ? 0.075 : 0.055)
        }
        return .clear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onToggle) {
                HStack(alignment: .center, spacing: 10) {
                    transportBadge

                    VStack(alignment: .leading, spacing: 2) {
                        Text(primaryTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(primaryTitle)

                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 6)

                    trailingStatus
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focused($isPrimaryFocused)
            .accessibilityLabel(accessibilityDescription)
            .accessibilityHint(isPlaying ? "Stops clip preview" : "Plays clip preview")
            .accessibilityAddTraits(isPlaying ? [.isSelected] : [])

            HStack(alignment: .center, spacing: 8) {
                MomentWaveformView(
                    url: moment.url,
                    duration: moment.duration,
                    isPlaying: isPlaying,
                    isHighlighted: isHovered || isKeyboardFocused,
                    playStartedAt: playStartedAt
                )
                .contentShape(.rect)
                .onTapGesture(perform: onToggle)

                HStack(spacing: 2) {
                    RowActionButton(
                        systemImage: "folder",
                        helpText: "Show in Finder",
                        accessibilityText: "Show \(primaryTitle) in Finder",
                        isEmphasized: isHovered || isKeyboardFocused || isPlaying,
                        isDestructive: false,
                        action: onReveal
                    )
                    RowActionButton(
                        systemImage: "trash",
                        helpText: "Move to Trash",
                        accessibilityText: "Delete \(primaryTitle)",
                        isEmphasized: isHovered || isKeyboardFocused || isPlaying,
                        isDestructive: true,
                        action: onDelete
                    )
                }
            }
            .padding(.leading, 38)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(surfaceFill, in: .rect(cornerRadius: 8, style: .continuous))
        // Distinct shapes for playback (leading capsule bar) vs keyboard focus
        // (outline ring) vs hover (soft neutral fill).
        .overlay(alignment: .leading) {
            if isPlaying {
                Capsule(style: .continuous)
                    .fill(Theme.signal)
                    .frame(width: 2.5, height: 28)
                    .padding(.leading, 1.5)
                    .accessibilityHidden(true)
            }
        }
        .overlay {
            if isKeyboardFocused {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isPlaying ? Color.primary.opacity(0.6) : Color.accentColor.opacity(0.85),
                        lineWidth: 1.5
                    )
            }
        }
        .onHover(perform: onHover)
        .contextMenu {
            Button(isPlaying ? "Stop preview" : "Play preview", action: onToggle)
            Button("Show in Finder", action: onReveal)
            Divider()
            Button("Move to Trash", role: .destructive, action: onDelete)
        }
    }

    private var transportBadge: some View {
        ZStack {
            Circle()
                .fill(transportFill)
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                .font(.system(size: isPlaying ? 9.5 : 10, weight: .semibold))
                .foregroundStyle(isPlaying ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .offset(x: isPlaying ? 0 : 0.75)
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }

    private var transportFill: Color {
        if isPlaying { return Theme.signal }
        if isHovered || isKeyboardFocused {
            return Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.13)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08)
    }

    @ViewBuilder
    private var trailingStatus: some View {
        HStack(spacing: 4) {
            if isPlaying {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.signal)
                    .accessibilityHidden(true)
            }
            if !durationText.isEmpty {
                Text(durationText)
                    .font(.system(size: 11, weight: isPlaying ? .semibold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(isPlaying ? AnyShapeStyle(Theme.signal) : AnyShapeStyle(.secondary))
            } else if isPlaying {
                Text("Playing")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.signal)
            }
        }
        .fixedSize()
    }

    private static func formatCapturedAt(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return "Today, \(date.formatted(date: .omitted, time: .shortened))"
        }
        if calendar.isDateInYesterday(date) {
            return "Yesterday, \(date.formatted(date: .omitted, time: .shortened))"
        }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct RowActionButton: View {
    let systemImage: String
    let helpText: String
    let accessibilityText: String
    let isEmphasized: Bool
    let isDestructive: Bool
    let action: () -> Void

    @State private var isButtonHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(foreground)
                .frame(width: 24, height: 22)
                .background(background, in: .rect(cornerRadius: 5, style: .continuous))
                .overlay {
                    if isFocused {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .help(helpText)
        .accessibilityLabel(accessibilityText)
        .onHover { isButtonHovered = $0 }
    }

    private var foreground: AnyShapeStyle {
        if isButtonHovered || isFocused {
            return isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary)
        }
        return AnyShapeStyle(.secondary.opacity(isEmphasized ? 0.92 : 0.52))
    }

    private var background: Color {
        guard isButtonHovered else { return .clear }
        return isDestructive ? Color.red.opacity(0.14) : Color.primary.opacity(0.09)
    }
}
