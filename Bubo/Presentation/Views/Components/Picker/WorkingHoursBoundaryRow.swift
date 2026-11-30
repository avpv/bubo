import SwiftUI

// MARK: - Working Hours Boundary Row

/// Thin horizontal divider that surfaces a working-hours boundary
/// (`workingHours.lowerBound` or `.upperBound`) as a draggable surface
/// inside the timeline. Sits at the head and tail of every day
/// section so each day's boundary rule reads as a visible, adjustable
/// object — Birman: «rules are objects on the screen». The handles
/// write per-day overrides (`OptimizerService.setWorkingHours(on:)`),
/// never the global default.
///
/// The row is interactive in two ways:
///
/// - **Step buttons** (▲ / ▼) on the trailing edge nudge the boundary
///   by ±1 hour. Cheaper than a slider for the common adjustment.
/// - **Vertical drag** on the row itself adjusts by ±1 hour per ~24 pt
///   of motion (clamped to 0…23 with the start < end invariant the
///   `OptimizerService.workingHoursStart` / `End` setters already
///   enforce). The drag updates the bound continuously so the user
///   sees the schedule reshape in real time.
///
/// The `kind` enum distinguishes start vs end so copy and bounds are
/// asymmetric: «Working hours start» / «Working hours end». Dragging
/// follows the timeline for both handles: up = earlier hour, down =
/// later hour — «pull the start up to start earlier», «pull the end
/// down to finish later».
struct WorkingHoursBoundaryRow: View {

    enum Kind {
        case start
        case end

        var label: String {
            switch self {
            case .start: "Working hours start"
            case .end:   "Working hours end"
            }
        }

        var icon: String {
            switch self {
            case .start: "sunrise"
            case .end:   "sunset"
            }
        }
    }

    let kind: Kind
    let hour: Int
    let onStep: (Int) -> Void  // delta in hours (typically ±1)

    @Environment(\.activeSkin) private var skin
    @State private var dragStartHour: Int? = nil
    @State private var lastAppliedDelta: Int = 0

    var body: some View {
        HStack(spacing: DS.Spacing.xs) {
            Image(systemName: kind.icon)
                .font(.system(size: 13, weight: skin.resolvedSymbolWeight, design: skin.resolvedFontDesign))
                .foregroundStyle(skin.resolvedTextTertiary)
                .opacity(0.7)
                .frame(width: DS.Size.iconSmall, alignment: .center)
                .accessibilityHidden(true)

            // Straight 18 pt hairline — matches the prototype `.wh-line .wh-rule`
            // (1 pt high, 18 pt wide) instead of a 28 pt capsule. The
            // straight rule reads as a measuring tick, not as a pill.
            Rectangle()
                .fill(skin.resolvedTextPrimary.opacity(DS.Fg.dividerOpacity))
                .frame(width: 18, height: 1)

            Text(kind.label)
                .font(.system(size: 12, weight: .regular, design: skin.resolvedFontDesign))
                .foregroundStyle(skin.resolvedTextTertiary)

            // Prototype `.wh-time`: fg-2 (secondary) bold, mono-tabular.
            // Brighter than the surrounding label but quieter than the
            // body text — a measuring readout, not a row title.
            Text(timeString)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(skin.resolvedTextSecondary)
                .monospacedDigit()

            Spacer(minLength: DS.Spacing.sm)

            // Step buttons — ↑ decreases (earlier in the day), ↓
            // increases (later). Minimum-weight haptic on each press
            // so the user feels the adjustment.
            stepButton(systemImage: "chevron.up", delta: -1, help: "One hour earlier")
            stepButton(systemImage: "chevron.down", delta: +1, help: "One hour later")
        }
        .padding(.horizontal, DS.Spacing.sm)
        .padding(.vertical, DS.Spacing.xxs)
        .contentShape(Rectangle())
        .help("Drag up or down to move this boundary")
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .local)
                .onChanged { value in
                    if dragStartHour == nil {
                        dragStartHour = hour
                        lastAppliedDelta = 0
                    }
                    // The timeline runs top-to-bottom, so drag up =
                    // earlier hour, drag down = later — the same
                    // direction the chevrons use. (The sign was
                    // inverted: dragging up pushed the boundary LATER,
                    // against both the chevrons and this comment.)
                    let stepPx: CGFloat = 24
                    let delta = Int((value.translation.height / stepPx).rounded())
                    let stepDelta = delta - lastAppliedDelta
                    if stepDelta != 0 {
                        Haptics.tap()
                        onStep(stepDelta)
                        lastAppliedDelta = delta
                    }
                }
                .onEnded { _ in
                    dragStartHour = nil
                    lastAppliedDelta = 0
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.label), \(timeString)")
        .accessibilityHint("Drag up or down, or use chevron buttons, to adjust the working-hours boundary")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(+1)
            case .decrement: onStep(-1)
            @unknown default: break
            }
        }
    }

    private var timeString: String {
        // Locale-aware HH:00 string. The settings model uses integer
        // hours, so the minute component is always 00 — we still
        // route through DateFormatter so 12-hour locales render
        // «9:00 AM» / «6:00 PM» rather than «09:00 / 18:00» in
        // contexts where the user's preference says otherwise.
        var components = DateComponents()
        components.hour = hour
        components.minute = 0
        let date = Calendar.current.date(from: components) ?? Date()
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f.string(from: date)
    }

    @ViewBuilder
    private func stepButton(systemImage: String, delta: Int, help: String) -> some View {
        // Prototype `.wh-step`: 22×22 px hit-area with a small radius so
        // a hover highlight reads as a button, not a tap-anywhere zone.
        Button {
            Haptics.tap()
            onStep(delta)
        } label: {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(skin.resolvedTextTertiary)
                .frame(width: 22, height: 22)
                .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
