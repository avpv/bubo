import SwiftUI
import BuboDomain

struct FullScreenAlertView: View {
    let event: CalendarEvent
    let minutesBefore: Int
    let onDismiss: () -> Void
    let onSnooze: (Int) -> Void
    /// J4: optional «Next» hint — surfaced quietly under the time row
    /// when there's a back-to-back event starting within ~10 min after
    /// the current one ends. Lets the user know «I have to be on time
    /// because something else is right behind this» before they tap
    /// Join. nil = no hint (no qualifying next event).
    var nextEvent: CalendarEvent? = nil

    /// J1: optional Join handler. When set, the «Join …» button +
    /// Return key call this instead of `onDismiss`, letting the host
    /// (`AppDelegate`) hand the alert off to a follow-up ribbon
    /// (`JoinRibbonView`) instead of vanishing entirely. nil = legacy
    /// behaviour: opening the URL and dismissing the alert in one
    /// gesture.
    var onJoin: ((URL) -> Void)? = nil

    @State private var isVisible = false
    @State private var joinHovered = false
    @State private var dismissHovered = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.activeSkin) private var skin

    private var skinAccent: Color {
        skin.isClassic ? Color.accentColor : skin.accentColor
    }

    /// True when a Join button shares the action row — Dismiss then
    /// wears the quiet outlined voice instead of a second solid pill.
    private var dismissIsQuiet: Bool {
        event.meetingLink != nil
    }

    private var skinSecondary: Color {
        skin.isClassic ? Color.accentColor.opacity(DS.Opacity.loudOverlay) : skin.resolvedSecondaryAccent
    }

    var body: some View {
        // HIG: Use TimelineView for time-based UI updates instead of Timer.publish
        TimelineView(.periodic(from: .now, by: 1)) { context in
        let secondsRemaining = max(Int(event.startDate.timeIntervalSince(context.date)), 0)
        // Past the start the numerals count UP — a frozen «00:00» under
        // «Started» said nothing about how late the user already is.
        let secondsElapsed = max(Int(context.date.timeIntervalSince(event.startDate)), 0)
        let snoozeOptions = Self.snoozeOptions(secondsRemaining: secondsRemaining)
        ZStack {
            // Background: material + skin-tinted overlay
            Rectangle()
                .fill(DS.Materials.overlay)
                .ignoresSafeArea()

            DS.Colors.overlayBackground
                .opacity(contrast == .increased ? DS.Opacity.overlayDark : DS.Opacity.overlayLight)
                .ignoresSafeArea()

            // Ambient skin glow behind content
            if !skin.isClassic {
                RadialGradient(
                    colors: [skinAccent.opacity(DS.Opacity.subtleBorder), skinSecondary.opacity(DS.Opacity.subtleFill), .clear],
                    center: .top,
                    startRadius: 0,
                    endRadius: 600
                )
                .ignoresSafeArea()
            }

            VStack(spacing: DS.Spacing.xxxl) {
                Spacer()

                bellIcon

                // HIG: Use semantic text styles that scale with Dynamic Type.
                // Hero `display` step from the four-step ramp — fullscreen
                // alert is the only surface licensed to use it.
                Text(headerText(secondsRemaining))
                    .font(DS.Typography.display(skin: skin))
                    .foregroundStyle(DS.Colors.onOverlay)

                // Live countdown timer.
                //
                // Birman: «urgency is not only color». Weight ramps from
                // `.regular` (calm, > 5 min) → `.semibold` (5 min threshold)
                // → `.bold` (2 min) → `.heavy` (last minute). Apple's
                // «no weight 500» rule — no `.medium` step. The user reads
                // urgency on a second channel that survives Reduce Motion +
                // Increased Contrast, where the red is desaturated and the
                // animation is stripped.
                //
                // Face: SF Pro Rounded with `monospacedDigit()` instead of the
                // monospaced design — the friendly Clock / Fitness countdown
                // face, but digits stay equal width so 1-Hz updates don't
                // shimmy. The weight transition is cross-faded.
                Text(secondsRemaining > 0 ? countdownText(secondsRemaining) : countdownText(secondsElapsed, zeroText: "00:00"))
                    .font(DS.Typography.heroCountdown(secondsRemaining: secondsRemaining))
                    .scaleEffect(1.5)
                    .foregroundStyle(countdownDisplayColor(secondsRemaining))
                    .shadow(color: countdownDisplayColor(secondsRemaining).opacity(DS.Opacity.half), radius: DS.Shadows.buttonRadius)
                    .contentTransition(.numericText())
                    .motionAwareAnimation(DS.Animation.countdownTick, value: secondsRemaining, reduceMotion: reduceMotion)
                    .animation(reduceMotion ? nil : DS.Animation.transitionInOut,
                               value: DS.Typography.countdownWeight(for: secondsRemaining))

                // Event title sits on the `headline` step (`.title3`) of the
                // four-step ramp — title2 / title were extra rungs that made
                // the alert read as «six sizes shouting at me».
                Text(event.title)
                    .font(DS.Typography.headline(skin: skin))
                    .foregroundStyle(DS.Colors.onOverlay)
                    .multilineTextAlignment(.center)
                    // A pasted-agenda title must not push the action
                    // row off a small display (§10).
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .padding(.horizontal, DS.Alert.titlePadding)

                HStack(spacing: DS.Spacing.xl) {
                    Label(event.formattedTimeRange, systemImage: "clock.fill")
                        .font(DS.Typography.body(skin: skin))
                        .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.nearOpaque))

                    if let location = event.location, !location.isEmpty {
                        // Locations are often full meeting URLs — one
                        // line, middle-truncated, instead of a wrapped
                        // paragraph next to the time.
                        Label(location, systemImage: "location.fill")
                            .font(DS.Typography.body(skin: skin))
                            .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.nearOpaque))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, DS.Alert.titlePadding)

                // J4: heads-up about the next back-to-back event.
                // Quiet single-line hint — the user is reading the
                // primary alert, this is a contextual aside, not a
                // second dominant voice (§1).
                if let next = nextEvent {
                    HStack(spacing: DS.Spacing.sm) {
                        Image(systemName: "arrow.right.to.line")
                            .font(.footnote)
                            .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.tertiaryText))
                        Text("Next \u{00B7} \(next.title) at \(next.formattedTime)")
                            .font(.footnote)
                            .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.tertiaryText))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .accessibilityLabel("Next event after this: \(next.title) at \(next.formattedTime)")
                }

                Spacer()

                // Action buttons — inline snooze for quick access
                VStack(spacing: DS.Spacing.xl) {
                    // Primary row: Dismiss leads, Join trails — the default
                    // action sits on the trailing side (HIG alerts: «always
                    // place the default button on the trailing side of a
                    // row», with the safe/cancel-like action leading).
                    HStack(spacing: DS.Spacing.xl) {
                        // Dismiss button — white pill with skin accent on hover
                        Button(action: {
                            Haptics.impact()
                            onDismiss()
                        }) {
                            Text("Dismiss")
                                .font(DS.Typography.headline(skin: skin))
                                // One primary per surface (PRINCIPLES §1):
                                // with a Join on the row, Dismiss steps
                                // back to a quiet outlined pill so the eye
                                // lands on Join. Alone, it IS the primary
                                // and keeps the solid fill.
                                .foregroundStyle(dismissIsQuiet
                                    ? DS.Colors.onOverlay
                                    : (dismissHovered ? skinAccent : DS.Colors.overlayBackground))
                                .padding(.horizontal, DS.Alert.dismissButtonPadding)
                                .padding(.vertical, DS.Spacing.lg)
                                .background(
                                    Capsule()
                                        .fill(DS.Colors.onOverlay.opacity(
                                            dismissIsQuiet
                                                ? (dismissHovered ? DS.Opacity.strongFill : DS.Opacity.mediumFill)
                                                : 1
                                        ))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            dismissIsQuiet
                                                ? DS.Colors.onOverlay.opacity(DS.Opacity.half)
                                                : skinAccent.opacity(dismissHovered ? 0.5 : 0),
                                            lineWidth: DS.Border.medium
                                        )
                                )
                                .shadow(color: DS.Colors.onOverlay.opacity(dismissIsQuiet ? 0 : (dismissHovered ? skin.hoverShadowOpacity(in: colorScheme) * 1.5 : skin.shadowOpacity(in: colorScheme) * 2)), radius: dismissHovered ? skin.hoverShadowRadius : skin.shadowRadius, y: dismissHovered ? skin.hoverShadowY : skin.shadowY)
                                .scaleEffect(dismissHovered ? 1.03 : 1.0)
                                .animation(skin.resolvedMicroAnimation, value: dismissHovered)
                        }
                        .buttonStyle(.plain)
                        .onHover { dismissHovered = $0 }
                        .keyboardShortcut(event.meetingLink != nil ? .escape : .return, modifiers: [])
                        .accessibilityLabel("Dismiss alert")

                        // Join meeting button — skin gradient fill
                        // A link with no recognised service still gets its
                        // button: Return joins either way, and a key hint
                        // that says «Return to join» over no Join button
                        // was a promise with nothing to point at.
                        if let meetingURL = event.meetingLink {
                            let serviceName = event.meetingServiceName ?? "Meeting"
                            Button {
                                Haptics.impact()
                                handleJoin(url: meetingURL)
                            } label: {
                                Label("Join \(serviceName)", systemImage: "video.fill")
                                    .font(DS.Typography.headline(skin: skin))
                                    .foregroundStyle(DS.contrastingForeground(for: skinAccent))
                                    .padding(.horizontal, DS.Alert.joinButtonPadding)
                                    .padding(.vertical, DS.Spacing.lg)
                                    // Flat accent fill + neutral shadow
                                    // (DESIGN_REVIEW R2): the gradient and
                                    // the accent glow were the last
                                    // gradient-button holdouts after the
                                    // ActionButtonStyle flattening.
                                    .background(Capsule().fill(skinAccent))
                                    .shadow(color: DS.Colors.overlayBackground.opacity(DS.Opacity.tertiaryText), radius: joinHovered ? skin.hoverShadowRadius * 1.3 : skin.hoverShadowRadius * 0.8, y: joinHovered ? skin.hoverShadowY : skin.shadowY)
                                    .scaleEffect(joinHovered ? 1.04 : 1.0)
                                    .animation(skin.resolvedMicroAnimation, value: joinHovered)
                            }
                            .buttonStyle(.plain)
                            .onHover { joinHovered = $0 }
                            .keyboardShortcut(.return, modifiers: [])
                            .accessibilityLabel("Join \(serviceName)")
                        }
                    }

                    // Snooze row — adaptive to remaining time
                    if !snoozeOptions.isEmpty {
                        HStack(spacing: DS.Spacing.md) {
                            Text("Snooze for")
                                .font(DS.Typography.body(skin: skin, weight: .regular))
                                .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.tertiaryText))

                            ForEach(Array(snoozeOptions.enumerated()), id: \.element) { index, minutes in
                                Button {
                                    Haptics.tap()
                                    onSnooze(minutes)
                                } label: {
                                    // The quiet leading digit is the chip's
                                    // key: 1, 2, 3 snooze from the keyboard
                                    // (handled by the host's key monitor).
                                    HStack(spacing: DS.Spacing.sm) {
                                        Text("\(index + 1)")
                                            .font(DS.Typography.machineHint)
                                            .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.tertiaryText))
                                        Text(DS.formatMinutes(minutes))
                                            .font(DS.Typography.body(skin: skin))
                                            .foregroundStyle(DS.Colors.onOverlay)
                                    }
                                        .padding(.horizontal, DS.Spacing.xl)
                                        .padding(.vertical, DS.Spacing.sm)
                                        .background(
                                            Capsule()
                                                .fill(DS.Materials.overlay)
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(
                                                    skinAccent.opacity(DS.Opacity.subtleBorder),
                                                    lineWidth: DS.Border.thin
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .help("Hide this alert and show it again in \(DS.formatMinutes(minutes)) (press \(index + 1))")
                                .accessibilityLabel("Snooze for \(minutes) \(minutes == 1 ? "minute" : "minutes")")
                            }
                        }
                    }
                }

                Text(keyHint(snoozeCount: snoozeOptions.count))
                    .font(.footnote)
                    .foregroundStyle(DS.Colors.onOverlay.opacity(DS.Opacity.tertiaryText))
                    .accessibilityHidden(true)

                Spacer().frame(height: DS.Alert.footerSpacer)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // HIG: Handle Escape key without hidden zero-size button hack
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
        .onKeyPress(.return) {
            if let meetingURL = event.meetingLink {
                handleJoin(url: meetingURL)
            } else {
                onDismiss()
            }
            return .handled
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        } // TimelineView
        .opacity(isVisible ? 1 : 0)
        .scaleEffect(isVisible ? 1 : (reduceMotion ? 1 : 0.92))
        .onAppear {
            Haptics.impact()
            isFocused = true
            if reduceMotion {
                isVisible = true
            } else {
                withAnimation(DS.Animation.smoothSpring) {
                    isVisible = true
                }
            }
        }
    }

    /// J1: routed Join handler. When the host wired `onJoin`, defer
    /// the meeting-URL open + dismiss orchestration to it (lets it
    /// show a follow-up ribbon). Falls back to the legacy «open +
    /// dismiss» flow when no handler is provided so callers that
    /// haven't been migrated still work.
    private func handleJoin(url: URL) {
        if let onJoin {
            onJoin(url)
        } else {
            NSWorkspace.shared.open(url)
            onDismiss()
        }
    }

    /// Snooze options adapted to how much time remains before the event starts.
    /// Shows shorter intervals when time is tight, longer ones when there's plenty of room.
    ///
    /// Static and nonisolated so the host's AppKit key monitor resolves
    /// digit keys against exactly the chips on screen.
    nonisolated static func snoozeOptions(secondsRemaining: Int) -> [Int] {
        let minutesLeft = secondsRemaining / 60
        if minutesLeft <= 0 { return [] } // event already started
        if minutesLeft <= 3 { return [1, 2] }
        if minutesLeft <= 7 { return [2, 5] }
        if minutesLeft <= 15 { return [5, 10] }
        if minutesLeft <= 30 { return [5, 10, 15] }
        return [10, 20, 30]
    }

    /// Countdown color: uses skin accent when plenty of time remains,
    /// falls back to urgency colors (warning/error) when imminent.
    private func countdownDisplayColor(_ secondsRemaining: Int) -> Color {
        if secondsRemaining <= 120 { return skin.resolvedDestructiveColor }
        if secondsRemaining <= 300 { return skin.resolvedWarningColor }
        return skinAccent
    }

    // MARK: - Bell Icon

    private var bellIcon: some View {
        // Reduce Motion strips the bounce entirely — a static bell, not a
        // slower one (HIG motion: honor Reduce Motion by removing
        // non-essential animation, not merely toning it down).
        let bell = Image(systemName: "bell.fill")
            .font(.system(size: DS.Size.alertIconSize))
            .foregroundStyle(
                LinearGradient(
                    colors: [skinAccent, skinSecondary],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .shadow(color: skinAccent.opacity(DS.Opacity.half), radius: DS.Shadows.glowRadius)
        return Group {
            if reduceMotion {
                bell
            } else {
                bell.symbolEffect(.bounce, options: .repeating.speed(0.4), value: isVisible)
            }
        }
    }

    // MARK: - Countdown

    /// Key-hint line under the actions — names only the keys that do
    /// something right now.
    private func keyHint(snoozeCount: Int) -> String {
        var parts = event.meetingLink != nil
            ? ["Return to join", "Esc to dismiss"]
            : ["Return or Esc to dismiss"]
        if snoozeCount > 0 {
            parts.append(snoozeCount == 1 ? "1 to snooze" : "1\u{2013}\(snoozeCount) to snooze")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    private func countdownText(_ secondsRemaining: Int, zeroText: String = "00:00") -> String {
        if secondsRemaining <= 0 {
            return zeroText
        }
        let minutes = secondsRemaining / 60
        let seconds = secondsRemaining % 60
        if minutes >= 60 {
            let hours = minutes / 60
            let mins = minutes % 60
            return String(format: "%d:%02d:%02d", hours, mins, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func headerText(_ secondsRemaining: Int) -> String {
        if secondsRemaining <= 0 {
            // Paired with the count-up numerals below.
            return "Running for"
        }
        return "Starts in"
    }
}
