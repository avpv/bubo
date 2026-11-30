import SwiftUI
import BuboDomain

struct EventRowView: View {
    // PRINCIPLES §9: facts are parameters, verbs are environment. The
    // row receives data and pre-computed flags below; every action it
    // can fire comes from `\.eventRowActions` (EventRowActions.swift).

    let event: CalendarEvent
    let reminderService: ReminderService

    /// True when this event is in the user's locked set — the optimizer
    /// keeps it fixed on every run via the implicit `.keepFixed` intent.
    /// Drives the «Pin in place / Unpin» context-menu label.
    var isLocked: Bool = false

    /// True when this event is in the user's excluded set — the
    /// optimizer skips it entirely via the implicit `.exclude` intent.
    /// Different from `isLocked`: locked events stay visible to the GA
    /// but are pinned in place, excluded events are
    /// pretended-not-to-exist.
    var isExcluded: Bool = false

    /// Optional 0…1 energy prediction for this event's start hour,
    /// sourced from `EnergyCheckInService.predictEnergy(atHour:)`.
    /// When ≥ 0.7 the row surfaces a tiny ⚡ glyph next to the title
    /// to flag «peak hour, good for focus». When ≤ 0.3 the glyph
    /// turns into a leaf (low-energy hint). Otherwise hidden — calm
    /// hours need no decoration. Reifies the `peakEnergy` /
    /// `lowEnergy` / `matchEnergyCurve` intents without requiring
    /// a separate energy column.
    var energyAtStartHour: Double? = nil

    /// When true, the row plays a brief highlight glow to draw attention
    /// to newly created/changed events after recipe application.
    var isFreshlyCreated: Bool = false

    /// True when the visible timeline spans more than one calendar.
    /// A per-row calendar caption only carries information when there
    /// is a choice of calendars; for the common one-calendar setup it
    /// repeats the same name down every row (PRINCIPLES §3) and steals
    /// width from the location, which then truncates.
    var showsCalendarName: Bool = true

    /// True when `Date()` falls inside `[event.startDate, event.endDate)`.
    /// Drives the «now» highlight — a brighter, thicker accent bar on
    /// the left edge — so the user can tell at a glance which event
    /// is currently happening without doing the time-arithmetic
    /// themselves. The host (MenuBarView) ticks once per minute and
    /// passes the resolved bool here so each row stays a pure View.
    var isHappeningNow: Bool = false

    @State var isHovered = false
    @State var isDisintegrating = false
    /// Birman: "if data disappears, the viewer should know why". A calm fade
    /// when an event naturally ends is legible; a particle explosion is not.
    @State var isFadingOut = false
    @State var pendingDeleteAction: (() -> Void)?
    @FocusState var isFocused: Bool

    /// Inline-rename state. `isEditingTitle` flips on a double-click on
    /// the title text and toggles the rendering of `eventDetails` between
    /// a `Text` and a `TextField`. While editing, the parent `Button`
    /// wrapper is bypassed so TextField clicks reach AppKit's text engine
    /// instead of being captured by the row tap-handler.
    @State var isEditingTitle = false
    @State var titleDraft = ""
    @FocusState var titleFieldFocused: Bool

    /// Drag-to-reschedule state. The gesture is a long-press → drag
    /// sequence (Apple Calendar's pattern), so a quick tap or a scroll
    /// drag never accidentally rescheduling — the press has to be held
    /// for ~0.35s before the drag arms. Once armed, vertical drag
    /// translates to a signed minute delta, snapped to a 5-minute grid.
    /// Each new snap bucket fires `Haptics.alignment()` so the user
    /// feels the magnetic catch even with eyes off the screen.
    @State var dragArmed = false
    @State var dragOffsetY: CGFloat = 0
    @State var dragMinuteDelta: Int = 0
    @State var lastSnappedDelta: Int = 0
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.activeSkin) var skin
    @Environment(\.eventRowActions) var actions

    var isLocal: Bool {
        event.isLocalEvent
    }

    var body: some View {
        // HIG: Use TimelineView for time-based UI updates
        TimelineView(.periodic(from: .now, by: 1)) { context in
            styledRow(now: context.date)
        }
    }

    // Level 4 (final): the timeline is now wrapped in a single platter
    // card (see MenuBarView.mainContent). Rows therefore shed their
    // individual platter backgrounds, drop shadows, AND their rounded
    // clipShape — the card's own rounded corners are the only curves
    // on the screen. Inside the card, rows are flat rectangles flush
    // to the card edges, exactly like form sections in AddEventView.
    // The progress fill renders directly on the card material; contrast
    // is unchanged because the fill's opacity already assumes a material
    // substrate underneath.
    @ViewBuilder
    private func progressBackground(now: Date) -> some View {
        // Quiet progress underline — a 1pt accent rule on the bottom edge
        // that fills as the event runs. Replaces the earlier full-row
        // accent fill, which made every "now" event read as visually
        // loaded against the lighter neighbours. Birman: density is
        // respect for attention; the fill was stealing attention from
        // the title. The underline still conveys "this is in progress"
        // without dimming the row's contents.
        GeometryReader { geo in
            let progress = eventProgress(now)
            if progress > 0 {
                let fillWidth = max(geo.size.width * progress, 8)
                let baseColor: Color = skin.isClassic ? DS.Colors.accent : skin.accentColor
                let fillOpacity: Double = contrast == .increased ? DS.Opacity.softAccent : DS.Opacity.mediumFill

                VStack {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(baseColor.opacity(fillOpacity))
                        .frame(width: fillWidth, height: 1)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // Freshly created highlight — brief glow after recipe application.
    // Rounded to the shared snippet-chrome radius so the flash reads as
    // the same surface the hover fill lives on.
    private var freshlyCreatedOverlay: some View {
        RoundedRectangle(cornerRadius: DS.Size.subtleCornerRadius, style: .continuous)
            .fill(skin.accentColor.opacity(isFreshlyCreated ? 0.20 : 0))
            .animation(DS.Animation.pulseQuick().repeatCount(3, autoreverses: true), value: isFreshlyCreated)
            .allowsHitTesting(false)
    }

    private var rowAccessibilityLabel: String {
        var label = event.title
        if event.isRecurring { label += ", recurring" }
        label += ", \(event.formattedTimeRange)"
        if let location = event.location { label += ", \(location)" }
        return label
    }

    private var rowAccessibilityHint: String {
        canDrag
            ? "Press Return to view details. Long-press and drag vertically to reschedule. Right-click for more actions."
            : "Press Return to view details. Right-click for more actions."
    }

    private func handleTimelineTick(_ now: Date) {
        // Detect event end and trigger a calm fade-out.
        guard !event.isUpcoming,
              !isDisintegrating,
              !isFadingOut,
              !reminderService.disintegratingEventIDs.contains(event.id) else { return }
        reminderService.beginDisintegration(for: event.id)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            isFadingOut = true
            try? await Task.sleep(for: .milliseconds(500))
            reminderService.completeDisintegration(for: event.id)
        }
    }

    private func handleDisintegrationComplete() {
        if let action = pendingDeleteAction {
            action()
            pendingDeleteAction = nil
        } else {
            withAnimation(DS.Animation.smoothSpring) {
                reminderService.completeDisintegration(for: event.id)
            }
        }
    }

    @ViewBuilder
    private func decoratedRow(now: Date) -> some View {
        rowStack(now: now)
            .frame(minHeight: DS.Size.rowMinHeight)
            // Birman: density is respect for attention. Prototype CSS pads
            // event rows by 6/0/6/12 — vertical breathing room is xs (4pt),
            // not sm (8pt). The earlier 8pt vertical wasted ~25% of every
            // popover for whitespace already supplied by the row's own
            // line-height.
            .padding(.vertical, DS.Spacing.xs)
            .padding(.horizontal, DS.Spacing.sm)
            .background(progressBackground(now: now))
            // Shared snippet chrome — the same hover fill and keyboard-
            // focus ring BacklogTaskRow wears, so the timeline and the
            // backlog read as two members of one row species instead of
            // two hand-rolled variants (flat vs rounded, glow vs ring).
            .snippetRowChrome(isHovered: isHovered, isFocused: isFocused)
            // Apple-philosophy «deference»: the timeline already lives
            // inside the popover's platter surface. A per-row hairline
            // would put a second border around every row — two surfaces
            // fighting. Rows are separated by their own spacing rhythm
            // and the day-section divider, not by individual frames.
            .overlay(freshlyCreatedOverlay)
            .onHover { hovering in
                withAnimation(skin.resolvedMicroAnimation) {
                    isHovered = hovering
                }
            }
            // HIG: Support keyboard navigation — focusable rows, Enter to open
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .animation(skin.resolvedMicroAnimation, value: isFocused)
            .onKeyPress(.return) {
                Haptics.tap()
                actions.tap?(event)
                return .handled
            }
    }

    @ViewBuilder
    private func interactiveRow(now: Date) -> some View {
        decoratedRow(now: now)
            // Drag-to-reschedule visual: lift the row off the timeline
            // while a drag is in flight. `zIndex(1)` keeps it on top of
            // neighbours so the offset doesn't read as «buried under
            // the row above».
            .offset(y: dragArmed ? dragOffsetY : 0)
            .scaleEffect(dragArmed ? 1.02 : 1.0, anchor: .leading)
            .shadow(color: dragArmed ? skin.accentColor.opacity(DS.Opacity.softAccent) : .clear,
                    radius: dragArmed ? 12 : 0, y: dragArmed ? 4 : 0)
            .zIndex(dragArmed ? 1 : 0)
            .animation(skin.resolvedMicroAnimation, value: dragArmed)
            // Scroll-aware transition: fade/scale as items enter/exit viewport
            .eventScrollTransition()
            // Drag-to-reschedule gesture (long-press 0.35s → vertical drag).
            // The mask is `.all` when the row is rescheduable so the Button's
            // tap recognition keeps running in parallel with the long-press
            // detector — both gestures fire on the same input stream. For
            // non-rescheduable rows we mask in `.subviews`, which disables
            // *this* simultaneous gesture while leaving the inner Button's
            // tap fully active. The earlier `including: .gesture` reading
            // looked right but actually means «enable the added gesture and
            // disable all other gestures on the view» — i.e. it switched the
            // Button off, leaving the row feeling dead on a quick click.
            .simultaneousGesture(rescheduleGesture, including: canDrag ? .all : .subviews)
            // Surface the proposed new time as an overlay capsule near the
            // leading edge of the row. The badge fades in as soon as the
            // drag arms, even at zero delta — that's how the user knows the
            // gesture is live and the next vertical move will register.
            .overlay(alignment: .topLeading) { rescheduleBadge }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(rowAccessibilityLabel)
            .accessibilityHint(rowAccessibilityHint)
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func styledRow(now: Date) -> some View {
        interactiveRow(now: now)
            // Calm fade-out when the event naturally ends (no particle explosion).
            .opacity(isFadingOut ? 0 : 1)
            .scaleEffect(isFadingOut ? 0.96 : 1.0, anchor: .leading)
            .animation(DS.Animation.smoothSpring, value: isFadingOut)
            .onChange(of: now) { handleTimelineTick(now) }
            // Disintegration is kept only for user-triggered deletes — it signals
            // an intentional, irreversible dismissal (softened by undo in the toast).
            .disintegrate(when: isDisintegrating) { handleDisintegrationComplete() }
            .contextMenu { contextMenuItems }
    }

    /// True when at least one optimizer verb is available for this event —
    /// gates the «Optimize» submenu so it never renders empty (HIG context
    /// menus: hide unavailable items, don't dim them).
    private var hasOptimizerMenuItems: Bool {
        actions.toggleLock != nil
            || actions.toggleExclude != nil
            || actions.findBetterTime != nil
            || (event.duration > 2 * 3600 && actions.splitTask != nil)
            || ((event.eventType == .pomodoro || event.title.localizedCaseInsensitiveContains("focus"))
                && actions.protectBlock != nil)
            || (event.eventType == .standard && !event.isTask
                && event.endDate.timeIntervalSince(event.startDate) >= TimeInterval(PomodoroDefaults.minimumConvertibleMinutes * 60)
                && actions.convertToPomodoro != nil)
            || actions.repeatLikeThis != nil
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Group {
            // Verbs every event has, local or synced: join and open.
            // An external-calendar row used to offer «Set Reminder» and
            // nothing else — its two most likely intents were missing
            // from the one menu that is supposed to list them all.
            if let meetingURL = event.meetingLink {
                Button {
                    Haptics.tap()
                    NSWorkspace.shared.open(meetingURL)
                } label: {
                    Label("Join \(event.meetingServiceName ?? "Meeting")", systemImage: "video")
                }
            }
            if let open = actions.tap {
                Button { open(event) } label: {
                    Label("Show Details", systemImage: "info.circle")
                }
            }
            Divider()

            // Frequent verbs first (HIG menus: list important or
            // frequently used items first): complete + edit lead, the
            // optimizer's long tail collapses into one submenu below.
            if isLocal {
                if event.isTask, event.taskStatus != .done, let completeTask = actions.completeTask {
                    Button {
                        Haptics.impact()
                        completeTask(event)
                    } label: {
                        Label("Complete Task", systemImage: "checkmark.circle.fill")
                    }
                }

                if let edit = actions.edit {
                    Button { edit(event) } label: {
                        Label("Edit\u{2026}", systemImage: "pencil")
                    }
                }

                Divider()
            }

            Section("Set Reminder") {
                reminderMenuItems
            }

            if isLocal {
                Divider()

                // Optimizer verbs — one submenu (HIG menus: group related
                // items; keep the root menu short). Pin / exclude flow
                // through `OptimizerService.lockedEventIds` /
                // `excludedEventIds` and inject intents on every Run.
                if hasOptimizerMenuItems {
                    Menu {
                        optimizerMenuItems
                    } label: {
                        Label("Optimize", systemImage: "wand.and.stars")
                    }
                }

                if event.meetingLink != nil || event.calendarName != nil {
                    if let quickHandler = actions.addPrepQuick {
                        // Quick-pick sub-menu — reifies meetingPrep at
                        // the per-event level with one-tap durations.
                        // Skips the palette round-trip the slower
                        // `actions.addPrep` path takes.
                        Menu {
                            Button("5 min") { quickHandler(event, 5) }
                            Button("10 min") { quickHandler(event, 10) }
                            Button("15 min") { quickHandler(event, 15) }
                            Button("30 min") { quickHandler(event, 30) }
                            if let addPrep = actions.addPrep {
                                Divider()
                                Button("Custom\u{2026}") { addPrep(event) }
                            }
                        } label: {
                            Label("Add Prep Time", systemImage: "note.text")
                        }
                    } else if let addPrep = actions.addPrep {
                        Button {
                            addPrep(event)
                        } label: {
                            Label("Add Prep Time", systemImage: "note.text")
                        }
                    }
                }

                Divider()
                if event.isRecurring {
                    Menu {
                        Button(role: .destructive) { triggerDeleteWithDisintegration { actions.deleteOccurrence?(event) } } label: {
                            Label("Delete This Event Only", systemImage: "trash")
                        }
                        Button(role: .destructive) { triggerDeleteWithDisintegration { actions.deleteSeries?(event) } } label: {
                            Label("Delete All Events", systemImage: "trash.fill")
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } else {
                    Button(role: .destructive) { triggerDeleteWithDisintegration { actions.delete?(event) } } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .labelStyle(.titleAndIcon)
    }

    /// The «Optimize» submenu body — every optimizer-facing verb for this
    /// event, hidden (not dimmed) when unavailable.
    @ViewBuilder
    private var optimizerMenuItems: some View {
        if let toggleLock = actions.toggleLock {
            Button {
                Haptics.impact()
                toggleLock(event)
            } label: {
                Label(
                    isLocked ? "Unpin from Schedule" : "Pin in Place",
                    systemImage: isLocked ? "pin.slash" : "pin"
                )
            }
            .help(isLocked
                  ? "The optimizer keeps this event fixed — unpin to let it move"
                  : "Keep this event fixed on every optimizer run")
        }

        if let toggleExclude = actions.toggleExclude {
            Button {
                Haptics.impact()
                toggleExclude(event)
            } label: {
                Label(
                    isExcluded
                        ? "Include in Optimization"
                        : "Exclude from Optimization",
                    systemImage: isExcluded ? "eye" : "eye.slash"
                )
            }
            .help(isExcluded
                  ? "Currently hidden from the optimizer — re-include to plan around it"
                  : "Optimizer plans around this event as if it doesn't exist")
        }

        if let findBetterTime = actions.findBetterTime {
            Button {
                findBetterTime(event)
            } label: {
                Label("Find Better Time", systemImage: "clock.arrow.circlepath")
            }
        }

        if event.duration > 2 * 3600, let splitTask = actions.splitTask {
            Button {
                splitTask(event)
            } label: {
                Label("Split into Sessions", systemImage: "scissors")
            }
        }

        if (event.eventType == .pomodoro || event.title.localizedCaseInsensitiveContains("focus")),
           let protectBlock = actions.protectBlock {
            Button {
                protectBlock(event)
            } label: {
                Label("Protect This Block", systemImage: "shield")
            }
        }

        // Convert a standard local event into Pomodoro. Hidden when:
        // - the event is already a Pomodoro session,
        // - it's a task (different conversion path),
        // - it's backed by an external calendar (we don't mutate
        //   other calendars' events),
        // - or it's shorter than one full Pomodoro work segment
        //   (`PomodoroDefaults.minimumConvertibleMinutes`).
        if event.eventType == .standard, !event.isTask,
           event.endDate.timeIntervalSince(event.startDate) >= TimeInterval(PomodoroDefaults.minimumConvertibleMinutes * 60),
           let convertToPomodoro = actions.convertToPomodoro {
            Button {
                convertToPomodoro(event)
            } label: {
                Label("Convert to Pomodoro", systemImage: "timer")
            }
        }

        // Cross-cutting #4: «Repeat from This Event…» — clone the
        // current event's shape into a future free slot. Useful
        // when the user wants a similar block again without
        // re-typing duration, reminders, location, and Pomodoro
        // config. Routed via the optimizer through the host's
        // callback, which can pre-fill `AddEventView` instead.
        if let repeatLikeThis = actions.repeatLikeThis {
            Button {
                repeatLikeThis(event)
            } label: {
                Label("Repeat from This Event\u{2026}", systemImage: "arrow.counterclockwise.circle")
            }
        }
    }

    @ViewBuilder
    private func rowStack(now: Date) -> some View {
        HStack(alignment: .center, spacing: 0) {
            // Tappable body — wrapped in a Button so SwiftUI cleanly
            // routes inner button taps (delete, reminder, join) to their
            // own actions. A parent `.onTapGesture` collides with the
            // hover-revealed minus button (taps fall through to "open
            // details"); using BacklogTaskRow's plain-Button pattern
            // avoids the gesture-priority issue entirely.
            //
            // While the title is being inline-edited, the parent Button
            // is intentionally bypassed: a TextField nested inside a
            // SwiftUI `Button` doesn't receive cursor-placement clicks,
            // so we render the row content directly and let AppKit's
            // text engine own the clicks for the duration of the edit.
            Group {
                if isEditingTitle {
                    rowContent(now: now)
                } else {
                    Button {
                        Haptics.tap()
                        actions.tap?(event)
                    } label: {
                        rowContent(now: now)
                    }
                    .buttonStyle(.plain)
                }
            }
            // Hover actions float OVER the row's trailing edge on their
            // own material capsule instead of joining the HStack. As a
            // sibling they took ~90 pt from the title the moment the
            // pointer arrived, so a two-line title re-wrapped under the
            // cursor and the row changed height while being aimed at.
            .overlay(alignment: .trailing) {
                if isHovered && !isEditingTitle {
                    hoverActions
                        .padding(.horizontal, DS.Spacing.sm)
                        .padding(.vertical, DS.Spacing.xs)
                        // Regular (not the skin's ultra-thin platter)
                        // material: the capsule sits on top of the
                        // title's tail and must hide it, not blur it.
                        .background(.regularMaterial, in: Capsule())
                }
            }

            // Join meeting — always visible when meeting link exists
            if let meetingURL = event.meetingLink {
                joinButton(meetingURL)
            }

        }
    }

    // MARK: - Join Button (always visible)

    private func joinButton(_ url: URL) -> some View {
        Button {
            Haptics.tap()
            NSWorkspace.shared.open(url)
        } label: {
            Label("Join", systemImage: "video.fill")
                .font(.footnote)
                .fontWeight(.regular)
        }
        // Tinted, not primary (DESIGN_REVIEW R1): a per-row action must
        // not wear the same treatment as the screen's one primary CTA
        // (footer «Add») — on a meeting-heavy day the old primary Joins
        // left the eye nowhere to land.
        .buttonStyle(.action(role: .tinted, size: .compact))
        .help("Join \(event.meetingServiceName ?? "meeting")")
        .accessibilityLabel("Join \(event.meetingServiceName ?? "meeting")")
    }

    // MARK: - Urgency Bar

    @ViewBuilder
    private func urgencyBar(_ now: Date) -> some View {
        // Per-event colour stripe — matches the prototype's
        // `.bb-event .stripe`: a 3pt-wide vertical bar that
        // `align-self: stretch` spans the full row height, so a
        // 3-line event reads as one coloured block from top to bottom.
        // Past rows fade, upcoming and «now» rows stay opaque.
        let baseColor: Color = event.colorTag?.color ?? skin.resolvedTextTertiary
        let opacity: Double = event.colorTag == nil
            ? 0.45
            : (event.isUpcoming || isHappeningNow ? 0.95 : 0.55)
        RowStateStripe(color: baseColor, opacity: opacity)
            .padding(.trailing, DS.Spacing.md)
            .accessibilityLabel(isHappeningNow ? "Happening now" : "")
    }

    // MARK: - Now pill (trailing badge)

    /// Filled accent capsule rendered in the row's trailing slot when
    /// the current time falls inside this event. Hidden for past /
    /// upcoming rows. Accent, not orange (DESIGN_REVIEW R1 / §7):
    /// «now» is one of the three things the accent is reserved FOR,
    /// and the old warning-orange pill both spent a status colour on a
    /// non-warning fact and split the row between two signal hues.
    @ViewBuilder
    private var nowPill: some View {
        if isHappeningNow {
            let accent = skin.isClassic ? DS.Colors.accent : skin.accentColor
            Text("Now")
                .font(DS.Typography.subhead(skin: skin, weight: .semibold))
                .foregroundStyle(DS.contrastingForeground(for: accent))
                .padding(.horizontal, DS.Spacing.sm)
                .padding(.vertical, DS.Spacing.xxs + 1)
                .background(Capsule().fill(accent))
                .accessibilityLabel("Happening now")
        }
    }

    // MARK: - Time Column

    private func timeColumn(_ now: Date) -> some View {
        VStack(spacing: DS.Spacing.xxs) {
            HStack(spacing: 0) {
                Text(event.formattedTime)
                    .font(.system(.footnote, design: skin.resolvedFontDesign, weight: .bold))
                    .foregroundStyle(skin.resolvedTextPrimary)
                Text("–")
                    .font(.system(.footnote, design: skin.resolvedFontDesign, weight: .bold))
                    .foregroundStyle(skin.resolvedTextSecondary)
                Text(event.formattedEndTime)
                    .font(.system(.footnote, design: skin.resolvedFontDesign, weight: .regular))
                    .foregroundStyle(skin.resolvedTextSecondary)
            }
            // Times never wrap or truncate (PRINCIPLES §10; HIG: inline
            // timestamps can crowd text and cause truncation). A 12-hour
            // locale widens the column instead of folding the range.
            .lineLimit(1)
            .fixedSize()

            // A countdown is a «today» fact. Past 24 h out («in 3 d 4 h»)
            // it only restates the day header the row already sits
            // under (PRINCIPLES §3) — a second line of noise per row.
            let until = timeUntilText(now)
            if !until.isEmpty {
                Text(until)
                    .font(.system(.footnote, design: skin.resolvedFontDesign, weight: .semibold))
                    // Neutral on every skin (DESIGN_REVIEW R1): a per-row
                    // accent countdown repeated down the timeline devalued
                    // the accent and drowned on same-hue wallpapers; the
                    // semibold weight already sets the fact apart (§7 —
                    // accent never marks routine per-row data).
                    .foregroundStyle(skin.resolvedTextSecondary)
                    .contentTransition(.numericText())
            }
        }
        .frame(minWidth: DS.Size.timeColumnWidth)
        .padding(.trailing, DS.Spacing.xs)
    }

    // MARK: - Row Content (shared between tappable + inline-edit modes)

    @ViewBuilder
    private func rowContent(now: Date) -> some View {
        // `.top` alignment + `maxHeight: .infinity` on the stripe lets
        // the colour bar `align-self: stretch` over the full row, even
        // when the title wraps to two lines.
        HStack(alignment: .top, spacing: 0) {
            urgencyBar(now)
            timeColumn(now)
            eventDetails
            Spacer(minLength: DS.Spacing.sm)
            nowPill
                .padding(.top, DS.Spacing.xxs)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Event Details

    private var eventDetails: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
            HStack(spacing: DS.Spacing.xs) {
                titleField

                if let segment = event.pomodoroSegment {
                    Image(systemName: segment.iconName)
                        .font(.system(size: DS.Size.iconSmall, weight: .regular))
                        .foregroundStyle(pomodoroSegmentColor(segment))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityLabel(segment.label)
                }

                // Energy hint glyph — shown only at the extremes (peak
                // ⚡ / low 🍃) so calm-energy hours stay decoration-free.
                // The threshold uses the same 0.7 / 0.3 split the
                // EnergyCheckInService uses internally for «high» /
                // «low» buckets, so the visual matches the service's
                // own intent.
                if let energy = energyAtStartHour, energy >= 0.7 || energy <= 0.3 {
                    // Energy hint glyphs read from the new
                    // `resolvedPeakEnergyColor` / `resolvedLowEnergyColor`
                    // skin tokens (commit 5c51ef2) so the colours flow
                    // from the same source the upcoming timeline-band
                    // overlay will use. Default mappings preserve the
                    // earlier accent / tertiary split exactly.
                    Image(systemName: energy >= 0.7 ? "bolt.fill" : "leaf")
                        .font(.system(size: DS.Size.iconSmall - 2, weight: .regular))
                        .foregroundStyle(energy >= 0.7
                                         ? skin.resolvedPeakEnergyColor
                                         : skin.resolvedLowEnergyColor)
                        .help(energy >= 0.7
                              ? "Peak energy hour — good for focus work"
                              : "Low energy hour — best for routine tasks")
                        .accessibilityLabel(energy >= 0.7 ? "Peak energy" : "Low energy")
                }

            }

            HStack(spacing: DS.Spacing.md) {
                // Meeting service name is omitted here — the Join button already
                // conveys it via tooltip/accessibility label, so showing it
                // alongside would duplicate the same information.
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin")
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedTextSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // The location is the row's fact; the calendar
                        // caption is context. When both compete for the
                        // meta line, the location wins the width.
                        .layoutPriority(1)
                }

                if showsCalendarName, let calName = event.calendarName {
                    Text(calName)
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedTextTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

}
