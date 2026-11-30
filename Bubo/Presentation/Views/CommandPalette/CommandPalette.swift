import SwiftUI
import BuboDomain
import BuboOptimizer

// MARK: - Command Palette
//
// Design (Birman):
// - "Let the machine sweat": user says WHAT, system figures out HOW
// - 3-5 smart suggestions based on current schedule context
// - Free text → AI composes intents automatically
// - Enter runs instantly, Esc closes, undo via toast
// - No categories, no phases, no "ACTIVE/SUGGESTED/MORE"
// - Power mode (⌥) reveals intent composer for advanced users
// - One action, one result, one undo

struct CommandPalette: View {
    @Environment(\.activeSkin) var skin
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var optimizerService: OptimizerService
    var reminderService: ReminderService
    var agentService: AgentService

    var seedEvent: CalendarEvent? = nil
    var seedTask: BacklogTask? = nil
    var seedSlotMinutes: Int? = nil
    var seedSlotStart: Date? = nil
    var seedSlotEnd: Date? = nil
    var seedPreset: OptimizationRequest? = nil

    var onDismiss: () -> Void
    var onApplied: (_ request: OptimizationRequest, _ undo: @escaping () -> Void) -> Void
    /// Cross-cutting #2: open the event detail for a search result. nil
    /// = the palette never surfaces event matches. Wired from
    /// `MenuBarView` to `navigation = .detail(event)` so the palette
    /// doubles as Bubo's spotlight for events without a separate
    /// search bar (§4 — don't add modes).
    var onOpenEvent: ((CalendarEvent) -> Void)? = nil

    // MARK: - State

    @State var searchText = ""
    @State var selectedIndex = 0
    @State var phase: Phase = .picking
    @State var dryRunPreview: String? = nil
    @State var dryRunTask: Task<Void, Never>? = nil
    @State var showPowerMode = false
    @State var composedRequest: OptimizationRequest? = nil
    @State var lastExecutedRequest: OptimizationRequest? = nil
    @State var conflicts: [IntentConflictDetector.Conflict] = []
    @State var appliedNotice: String? = nil
    @State var workingTask: Task<Void, Never>? = nil
    /// Disclosure state for the «All presets» catalogue section. False
    /// by default so the palette stays glanceable on first open; the
    /// user expands it explicitly when they want the full preset
    /// catalogue. Birman: «don't show 50 options at once where
    /// six cover 90% of cases».
    @State var showAllIntents: Bool = false
    @State var composerPreview: String? = nil
    @State var composerPreviewTask: Task<Void, Never>? = nil
    /// Row the keyboard last moved to — the scroll view follows this,
    /// not `selectedIndex`, so hovering a half-visible row with the
    /// pointer never makes the list jump under the cursor.
    @State var keyboardScrollTarget: Int? = nil
    @FocusState var isSearchFocused: Bool

    enum Phase: Equatable {
        case picking
        case working(String, intentName: String?)
        case applied([EventInfo], resolutions: [ActionableResolution])
        case failed(message: String, resolutions: [ActionableResolution])
        /// The user undid the applied plan from inside the palette. A
        /// neutral outcome, not an error — it used to borrow `.failed`
        /// and its warning triangle.
        case undone(resolutions: [ActionableResolution])

        static func == (lhs: Phase, rhs: Phase) -> Bool {
            switch (lhs, rhs) {
            case (.picking, .picking): return true
            case (.undone, .undone): return true
            case (.working(let a, let an), .working(let b, let bn)): return a == b && an == bn
            case (.applied(let a, _), .applied(let b, _)): return a == b
            case (.failed(let a, _), .failed(let b, _)): return a == b
            default: return false
            }
        }
    }

    struct EventInfo: Equatable, Identifiable {
        let id: String
        let title: String
        let timeRange: String
    }

    // MARK: - Smart Suggestions

    /// 3-5 context-aware suggestions ranked by algorithm.
    private var suggestions: [SmartSuggestion] {
        // Seed context overrides (not ranked — explicit user intent)
        if let event = seedEvent {
            return [
                SmartSuggestion(
                    label: "Reschedule \u{201C}\(event.title)\u{201D}",
                    request: OptimizationRequest(
                        .onlyOptimize(eventIds: [event.id]),
                        .horizon(.today), .speed(.quick), .scenarios(count: 3),
                        name: "Reschedule"
                    )
                ),
                SmartSuggestion(
                    label: "Find better time",
                    request: OptimizationRequest(
                        .onlyOptimize(eventIds: [event.id]),
                        .findSlotsForBacklog,
                        .horizon(.today), .speed(.quick), .scenarios(count: 1),
                        name: "Find better time"
                    )
                ),
            ]
        }

        // Per-task scope: row's right-click → «Reschedule…» seeds the task
        // here. The optimizer schedules just this one backlog task into a
        // free slot, mirroring the per-event «Reschedule» flow above.
        if let task = seedTask {
            return [
                SmartSuggestion(
                    label: "Schedule \u{201C}\(task.title)\u{201D}",
                    request: OptimizationRequest(
                        .includeBacklogTasks(ids: [task.id]),
                        .horizon(.today), .speed(.quick), .scenarios(count: 3),
                        name: "Schedule task"
                    )
                ),
                SmartSuggestion(
                    label: "Find best time",
                    request: OptimizationRequest(
                        .includeBacklogTasks(ids: [task.id]),
                        .findSlotsForBacklog,
                        .prioritizeFocus(),
                        .horizon(.today), .speed(.quick), .scenarios(count: 1),
                        name: "Find best time"
                    )
                ),
            ]
        }

        if let minutes = seedSlotMinutes {
            // Pin requests to the clicked slot's time window.
            // In findSlotsOnly mode existing events are fixed obstacles,
            // so narrowing working hours constrains only new blocks.
            var focusRequest = OptimizationRequest.findFocus(minutes: minutes, period: nil)
            pinToSlot(&focusRequest)
            let focusSuggestion = SmartSuggestion(
                label: "Focus \(minutes)\u{00A0}min",
                request: focusRequest
            )

            guard let backlog = optimizerService.backlogService,
                  !backlog.schedulable.isEmpty else {
                return [focusSuggestion]
            }

            var backlogRequest = OptimizationRequest.scheduleBacklog
            // Cap total task duration to slot size so the optimizer
            // schedules a subset that fits instead of failing.
            backlogRequest.add(.capTotal(minutesPerDay: minutes))
            pinToSlot(&backlogRequest)
            let taskSuggestion = SmartSuggestion(
                label: "Fill with tasks (\(backlog.schedulable.count))",
                request: backlogRequest
            )

            // Urgent/overdue context → tasks first; otherwise focus first.
            let tasksFirst = !backlog.overdue.isEmpty || !backlog.urgent(withinDays: 2).isEmpty
            return tasksFirst
                ? [taskSuggestion, focusSuggestion]
                : [focusSuggestion, taskSuggestion]
        }

        // Algorithm-ranked suggestions
        guard let backlog = optimizerService.backlogService else {
            return [SmartSuggestion(label: "Organize day", request: .organizeDay)]
        }
        let ranker = QuickActionRanker(
            backlogService: backlog,
            reminderService: reminderService,
            intentLearner: optimizerService.intentLearner
        )
        return ranker.rank(limit: 5).map { scored in
            SmartSuggestion(label: scored.action.label, request: scored.action.request)
        }
    }

    struct SmartSuggestion: Identifiable {
        let id = UUID()
        let label: String
        let request: OptimizationRequest
    }

    // MARK: - Search

    private var searchResults: [SmartSuggestion] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }

        return IntentPresets.all
            .filter { $0.matchesSearch(query) }
            .prefix(5)
            .map { SmartSuggestion(label: $0.name ?? "Optimize", request: $0) }
    }

    var visibleItems: [SmartSuggestion] {
        searchText.isEmpty ? suggestions : searchResults
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            Rectangle()
                .fill(DS.Colors.overlayBackground.opacity(DS.Opacity.strongFill))
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }

            card
                .padding(.horizontal, DS.Spacing.md)
                .padding(.top, DS.Spacing.xl)
                .frame(maxHeight: .infinity, alignment: .top)

            shortcuts
        }
        .onAppear {
            if let seed = seedPreset {
                composedRequest = seed
                showPowerMode = true
            }
            isSearchFocused = true
            refreshPreview()
        }
        .onDisappear {
            dryRunTask?.cancel()
            workingTask?.cancel()
        }
    }

    // MARK: - Card

    private var card: some View {
        VStack(spacing: 0) {
            searchField
            SkinSeparator()
            content
        }
        .skinPlatter(skin)
        // Command palette is a modal surface floating above the popover body
        // — z2 plane so its depth reads against the z1 cards underneath.
        .skinPlatterDepth(skin, level: .z2)
        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
    }

    /// Event search results that join the ↑/↓ walk after the preset
    /// rows — they used to be mouse-only, so typing a meeting's name
    /// and pressing ↩ ran a preset (or asked the AI) instead of
    /// opening the meeting.
    var keyboardEvents: [CalendarEvent] {
        onOpenEvent == nil ? [] : matchingEvents
    }

    // MARK: - Keyboard selection model
    //
    // ONE ordered list of every actionable row on screen, top to
    // bottom. `selectedIndex` indexes into it; ↑/↓ walk it, ↩ activates
    // the row under the cursor, the footer hint names it, and hover
    // moves the same cursor. Sections render their rows with the index
    // this list assigns them (`…RowBase` below), so there is no second
    // source of truth for «which row is N».

    enum PaletteRow {
        case suggestion(SmartSuggestion)
        case event(CalendarEvent)
        case preset(label: String, request: OptimizationRequest)
    }

    /// The six curated «Plan today» rows — shared by the section view
    /// and the keyboard list so the two can't drift apart.
    static let planTodayRows: [(icon: String, label: String, request: OptimizationRequest)] = [
        (icon: "wand.and.stars", label: "Organize today", request: OptimizationRequest.organizeDay),
        (icon: "calendar.badge.plus", label: "Schedule tasks", request: OptimizationRequest.scheduleBacklog),
        (icon: "brain.head.profile", label: "Find 2 h focus", request: OptimizationRequest.findFocus(minutes: 120, period: .morning)),
        (icon: "exclamationmark.circle", label: "Deadline mode", request: OptimizationRequest.deadlineMode),
        (icon: "person.2", label: "Batch meetings", request: OptimizationRequest.batchMeetingsPreset),
        (icon: "calendar", label: "Plan whole week", request: OptimizationRequest.planWeek),
    ]

    /// True when the «Plan today» + «All presets» sections are on
    /// screen (same gate `pickingContent` renders them under).
    var showsCatalogue: Bool {
        searchText.isEmpty
            && seedEvent == nil && seedTask == nil && seedSlotMinutes == nil
            && !showPowerMode
    }

    /// Every actionable row currently on screen, in visual order.
    var selectableRows: [PaletteRow] {
        var rows: [PaletteRow] = visibleItems.map { PaletteRow.suggestion($0) }
        rows += keyboardEvents.map { PaletteRow.event($0) }
        if showsCatalogue {
            rows += Self.planTodayRows.map { PaletteRow.preset(label: $0.label, request: $0.request) }
            if showAllIntents {
                rows += IntentPresets.all.map { PaletteRow.preset(label: $0.name ?? "Optimize", request: $0) }
            }
        }
        return rows
    }

    /// Index of the first «Plan today» row in `selectableRows`.
    var planTodayRowBase: Int {
        visibleItems.count + keyboardEvents.count
    }

    /// Index of the first «All presets» catalogue row.
    var catalogueRowBase: Int {
        planTodayRowBase + Self.planTodayRows.count
    }

    /// The row under the cursor. A stale index (the list shrank) clamps
    /// to the last row rather than selecting nothing.
    var selectedRow: PaletteRow? {
        let rows = selectableRows
        guard !rows.isEmpty else { return nil }
        return rows[max(0, min(selectedIndex, rows.count - 1))]
    }

    /// What ↩ will do, in the footer hint's words.
    private var selectedRowHint: String? {
        guard let row = selectedRow else { return nil }
        switch row {
        case .suggestion(let item): return item.label
        case .event(let event): return "open \u{201C}\(event.title)\u{201D}"
        case .preset(let label, _): return label
        }
    }

    private func move(_ delta: Int) {
        let count = selectableRows.count
        guard count > 0 else { return }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
        keyboardScrollTarget = selectedIndex
    }

    /// Keep the cursor on a real row after the list shrinks (catalogue
    /// collapsed, power mode opened).
    private func clampSelection() {
        let count = selectableRows.count
        selectedIndex = count == 0 ? 0 : max(0, min(selectedIndex, count - 1))
    }

    /// Stable scroll id for the row at `index`.
    static func rowID(_ index: Int) -> String { "palette-row-\(index)" }

    /// Selection wash shared by event and preset rows (suggestion rows
    /// keep their own top-row treatment).
    private func selectionWash(_ index: Int) -> some View {
        RoundedRectangle(cornerRadius: DS.Size.subtleCornerRadius)
            .fill(selectedIndex == index
                ? skin.accentColor.opacity(DS.Opacity.mediumFill)
                : Color.clear)
    }

    // MARK: - Search Field

    private var searchField: some View {
        HStack(spacing: DS.Spacing.sm) {
            Image(systemName: phaseIcon)
                .font(DS.Typography.body(skin: skin))
                .foregroundStyle(phaseColor)
                .symbolEffect(.pulse, isActive: isBusy)
                .frame(width: 18)

            TextField(placeholder, text: $searchText)
                .textFieldStyle(.plain)
                .font(DS.Typography.headline(skin: skin))
                .focused($isSearchFocused)
                .disabled(isBusy)
                .onSubmit { handleSubmit() }
                // Arrow keys are claimed ON the focused field — attached
                // to the card they depended on events bubbling past the
                // field, and AppKit's text navigation could eat ↑/↓
                // before the selection ever moved (HIG search: results
                // must be keyboard-navigable).
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onChange(of: searchText) {
                    selectedIndex = 0
                    composedRequest = nil
                    showPowerMode = false
                }

            if !isBusy {
                Button {
                    if searchText.isEmpty {
                        onDismiss()
                    } else {
                        searchText = ""
                        isSearchFocused = true
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedTextTertiary)
                }
                .buttonStyle(.plain)
                .help(searchText.isEmpty ? "Close" : "Clear search")
                .accessibilityLabel(searchText.isEmpty ? "Close" : "Clear search")
            }
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.vertical, DS.Spacing.md)
    }

    private var phaseIcon: String {
        switch phase {
        // The idle field is a live incremental search over events and
        // presets, so it wears the standard Search icon (HIG search
        // fields); the busy/applied/failed states keep their status
        // glyphs.
        case .picking: "magnifyingglass"
        case .working: "hourglass"
        case .applied: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .undone: "arrow.uturn.backward.circle"
        }
    }

    private var phaseColor: Color {
        switch phase {
        case .picking, .working: skin.accentColor
        case .applied: skin.resolvedSuccessColor
        case .failed: skin.resolvedWarningColor
        case .undone: skin.resolvedTextSecondary
        }
    }

    private var isBusy: Bool {
        if case .working = phase { return true }
        return false
    }

    private var placeholder: String {
        if seedEvent != nil { return "What to do with this event?" }
        if seedTask != nil { return "What to do with this task?" }
        if seedSlotMinutes != nil { return "Fill this slot\u{2026}" }
        // Names what the field actually searches (HIG search fields:
        // placeholder text reinforces the scope of the search).
        return "Search events or plan your day\u{2026}"
    }

    // MARK: - Content

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch phase {
                    case .picking: pickingContent
                    case .working(let label, let intentName): statusView(label, intentName: intentName)
                    case .applied(let events, let resolutions): appliedView(events, resolutions: resolutions)
                    case .failed(let message, let resolutions): failedView(message, resolutions: resolutions)
                    case .undone(let resolutions): undoneView(resolutions: resolutions)
                    }
                }
                .padding(.vertical, DS.Spacing.sm)
            }
            .frame(maxHeight: showPowerMode ? 440 : 300)
            .scrollContentBackground(.hidden)
            // The list is taller than the card once the catalogue is
            // open — keep the keyboard cursor in view.
            .onChange(of: keyboardScrollTarget) { _, target in
                guard let target else { return }
                withAnimation(DS.Animation.quick) {
                    proxy.scrollTo(Self.rowID(target))
                }
            }
            .onChange(of: showAllIntents) { clampSelection() }
            .onChange(of: showPowerMode) { clampSelection() }
        }
    }

    // MARK: - Picking (Simple Mode)

    /// Picking-phase body — restructured into a clear vertical flow:
    ///
    ///   1. Burnout Rescue       (urgent, energy-driven, top of stack)
    ///   2. RIGHT NOW            (dynamic ranker suggestions)
    ///   3. PLAN TODAY           (6 outcome-named presets)
    ///   4. ALL INTENTS          (collapsed-by-default catalogue)
    ///   5. Power-mode composer  (when active)
    ///
    /// Each section is independently gated: search input collapses
    /// 2-4 in favour of the search results / AI fallback; a seed
    /// context (event/task/slot) drives only the focused suggestions
    /// in section 2 since the user is already in a specific scope.
    /// Power mode (5) replaces the «PLAN TODAY» section to keep the
    /// surface area finite.
    ///
    /// Birman: «hierarchy from the nature of the data» — urgent rescue is on
    /// top, common day-scope recipes are visible by default, the
    /// long tail of intents is one disclosure away.
    @ViewBuilder
    private var pickingContent: some View {
        if shouldShowBurnoutRescue {
            burnoutRescueButton
        }

        rightNowSection

        // Cross-cutting #2: Events search. Matches today + future
        // events by title / location while the user types, surfacing
        // them as a separate section below the dynamic ranker
        // suggestions. Selecting a row opens the event detail —
        // turning ⌘K into Bubo's spotlight without adding a
        // dedicated search bar (§4 — don't add modes).
        if !matchingEvents.isEmpty, onOpenEvent != nil {
            SkinSeparator()
            eventsSection
        }

        if searchText.isEmpty,
           seedEvent == nil, seedTask == nil, seedSlotMinutes == nil,
           !showPowerMode {
            SkinSeparator()
            planTodayPresets

            SkinSeparator()
            allIntentsSection
        }

        // Power mode (intent composer) — replaces Plan today / All
        // intents when active so we don't stack three full-width
        // sections in one popover.
        if showPowerMode, let request = composedRequest {
            SkinSeparator()
            powerModeComposer(request)
        }

        footer
    }

    /// Footer with keyboard hints. Birman: label describes the specific
    /// action, not a generic verb.
    @ViewBuilder
    private var footer: some View {
        HStack(spacing: DS.Spacing.md) {
            // ↩ must name what `handleSubmit` will actually do: the
            // composed request in power mode, else the selected row,
            // else the AI fallback. With nothing to run the hint is
            // omitted rather than promising a no-op «run».
            if showPowerMode, composedRequest != nil {
                hint("↵", "run custom plan")
            } else if let rowHint = selectedRowHint {
                hint("↵", rowHint)
            } else if !searchText.isEmpty {
                hint("↵", "ask AI")
            }
            if selectableRows.count > 1 {
                hint("↑↓", "select")
            }
            if !showPowerMode {
                hint("⌥E", "customize")
            }
            Spacer()
            Button { onDismiss() } label: {
                hint("esc", "close")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, DS.Spacing.md)
        .padding(.top, DS.Spacing.sm)
        .padding(.bottom, DS.Spacing.xs)
    }

    /// Whether the burnout-rescue card should appear at the top of the
    /// picking content — surfaces when the energy-check-in service has
    /// recent data showing a low energy reading at the current hour
    /// AND the search field is empty (typing replaces the section).
    private var shouldShowBurnoutRescue: Bool {
        guard searchText.isEmpty,
              let checkInService = optimizerService.energyCheckInService,
              let energy = checkInService.predictEnergy(
                atHour: Calendar.current.component(.hour, from: Date())
              ) else { return false }
        return energy <= 2.5
    }

    @ViewBuilder
    private var burnoutRescueButton: some View {
        Button {
            var newReq = OptimizationRequest()
            newReq.add(.limitToTopTasks(count: 2))
            newReq.add(.protectLunch(start: 12, end: 14))
            newReq.add(.breakEvery(workMinutes: 45, breakMinutes: 15))
            newReq.add(.noEventsAfter(hour: 18))

            composedRequest = newReq
            showPowerMode = true
            runRequest(newReq)
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: "lifepreserver.fill")
                    .font(DS.Typography.body(skin: skin))
                    .foregroundStyle(skin.resolvedWarningColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lighten My Day")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(skin.resolvedWarningColor)
                    Text("Your energy looks low. Keeps your top 2 tasks, adds breaks, and ends the day by 18:00.")
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedWarningColor.opacity(DS.Opacity.overlayDark))
                }
            }
            .padding(.vertical, DS.Spacing.sm)
            // md — the rescue text sits on the same axis as the rows
            // below it; the red band spans the card like a banner.
            .padding(.horizontal, DS.Spacing.md)
            .background(skin.resolvedWarningColor.opacity(DS.Opacity.lightFill))
            .clipShape(RoundedRectangle(cornerRadius: DS.Size.subtleCornerRadius))
        }
        .buttonStyle(.plain)
        .padding(.bottom, DS.Spacing.xs)
    }

    /// Dynamic ranker output (or search results, or AI fallback). The
    /// «RIGHT NOW» section header is shown only when the section
    /// reflects current-context suggestions (search empty, no seed
    /// context, ranker produced items). Search results and AI
    /// fallback render below the same `VStack` without the section
    /// header so the user reads them as «direct response to my
    /// query», not «system observation».
    @ViewBuilder
    private var rightNowSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            if searchText.isEmpty,
               !visibleItems.isEmpty,
               seedEvent == nil, seedTask == nil, seedSlotMinutes == nil {
                SectionLabel(text: "Right now")
                    .padding(.horizontal, DS.Spacing.md)
                    .padding(.top, DS.Spacing.xxs)
                    .padding(.bottom, DS.Spacing.xxs)
            }

            ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                suggestionRow(item, index: index)
            }

            if visibleItems.isEmpty && !searchText.isEmpty {
                // A row that names a verb must respond to a click
                // (§5) — it used to be inert text reachable only via ↩.
                Button {
                    askAI(searchText)
                } label: {
                    HStack(spacing: DS.Spacing.sm) {
                        Image(systemName: "sparkles")
                            .font(DS.Typography.body(skin: skin))
                            .foregroundStyle(skin.accentColor)
                            .frame(width: 18)
                        Text("Ask AI: \u{201C}\(searchText)\u{201D}")
                            .font(.subheadline.weight(.regular))
                            .foregroundStyle(skin.resolvedTextPrimary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, DS.Spacing.sm)
                    .padding(.horizontal, DS.Spacing.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Describe the plan in your own words \u{2014} the assistant turns it into planner rules")
            }
        }
        // No outer inset: every palette section shares one md text
        // axis. The extra sm here pushed this section's rows and its
        // «Right now» rubric off the grid the preset sections sit on.
    }

    // MARK: - Events Search (Cross-cutting #2)

    /// Cross-cutting #2 cap. Surfacing more than 5 events would crowd
    /// the picker; the ones that don't fit teach the user to refine
    /// the query.
    private static let maxEventResults = 5

    /// Cross-cutting #2: case-insensitive substring match on title +
    /// location. Limited to upcoming + today's events so we don't
    /// turn the palette into an archive search. Returns up to
    /// `maxEventResults` items, sorted chronologically.
    private var matchingEvents: [CalendarEvent] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Same one-character threshold as the preset filter — both result
        // sections appear and refine on the same keystroke (HIG search
        // fields: results refine continuously as the text grows; the
        // 5-item cap keeps a one-letter query from flooding the list).
        guard !query.isEmpty else { return [] }

        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())

        return reminderService.allEvents
            .filter { event in
                guard event.endDate >= startOfToday else { return false }
                if event.title.lowercased().contains(query) { return true }
                if let location = event.location, location.lowercased().contains(query) { return true }
                return false
            }
            .sorted { $0.startDate < $1.startDate }
            .prefix(Self.maxEventResults)
            .map { $0 }
    }

    @ViewBuilder
    private var eventsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DS.Spacing.xs) {
                SectionLabel(text: "Events")
                Spacer(minLength: 0)
                Text("\(matchingEvents.count)")
                    .font(DS.Typography.machineHint)
                    .foregroundStyle(skin.resolvedTextTertiary)
            }
            .padding(.horizontal, DS.Spacing.md)
            .padding(.top, DS.Spacing.xxs)
            .padding(.bottom, DS.Spacing.xxs)

            ForEach(Array(matchingEvents.enumerated()), id: \.element.id) { offset, event in
                let rowIndex = visibleItems.count + offset
                Button {
                    Haptics.tap()
                    onOpenEvent?(event)
                    onDismiss()
                } label: {
                    HStack(alignment: .top, spacing: DS.Spacing.sm) {
                        Image(systemName: "calendar")
                            .font(DS.Typography.body(skin: skin))
                            .foregroundStyle(skin.accentColor)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title)
                                .font(.subheadline.weight(.regular))
                                .foregroundStyle(skin.resolvedTextPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("\(event.formattedDate) \u{00B7} \(event.formattedTimeRange)")
                                .font(DS.Typography.machineHint)
                                .foregroundStyle(skin.resolvedTextTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, DS.Spacing.xxs)
                    .padding(.horizontal, DS.Spacing.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Same selection wash as the preset rows, so the
                // keyboard cursor is visible when it walks into events.
                .background(selectionWash(rowIndex))
                .onHover { if $0 { selectedIndex = rowIndex } }
                .id(Self.rowID(rowIndex))
            }
        }
        // No outer inset — same md text axis as every other section.
    }

    /// «ALL PRESETS» — the full planner catalogue, collapsed by default.
    /// The disclosure header carries a «Show ▾» / «Hide ▴» chevron
    /// and the count so the user knows what they're hiding/revealing.
    /// When expanded, the catalogue renders GROUPED by
    /// `IntentPresets.allCategories` (Planning / Focus / Deadlines /
    /// Meetings / Energy / Adjustments) with per-preset icons — the
    /// planner's whole vocabulary in one organised place. This is the
    /// single catalogue: the chip rail's «Plan» chip and ⌘K both land
    /// here. Birman: «don't show 50 options at once» — power users
    /// find them, casual users don't trip over them.
    @ViewBuilder
    private var allIntentsSection: some View {
        let categories = IntentPresets.allCategories
        let totalCount = IntentPresets.all.count
        VStack(alignment: .leading, spacing: 2) {
            Button {
                Haptics.tap()
                withAnimation(DS.Animation.quick) {
                    showAllIntents.toggle()
                }
            } label: {
                HStack(spacing: DS.Spacing.xs) {
                    SectionLabel(text: "All presets")
                    Spacer(minLength: 0)
                    Text("\(totalCount)")
                        .font(DS.Typography.machineHint)
                        .foregroundStyle(skin.resolvedTextTertiary)
                    Image(systemName: showAllIntents ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(skin.resolvedTextTertiary)
                }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showAllIntents
                  ? "Hide the full preset catalogue"
                  : "Show every preset (\(totalCount) total)")
            .accessibilityLabel("All presets, \(totalCount)")
            .accessibilityValue(showAllIntents ? "Expanded" : "Collapsed")

            if showAllIntents {
                // Running offset of each category's first preset inside
                // the flat `IntentPresets.all` order `selectableRows`
                // appends — category order and preset order match it.
                let offsets = categories.reduce(into: [Int]()) { acc, category in
                    acc.append((acc.last ?? 0) + category.presets.count)
                }
                // Resolved once — the base walks the suggestion ranker.
                let catalogueBase = catalogueRowBase
                ForEach(Array(categories.enumerated()), id: \.element.id) { categoryIndex, category in
                    let categoryBase = catalogueBase + (categoryIndex == 0 ? 0 : offsets[categoryIndex - 1])
                    Text(category.name)
                        .font(DS.Typography.machineHint)
                        .foregroundStyle(skin.resolvedTextTertiary)
                        .padding(.horizontal, DS.Spacing.md)
                        .padding(.top, DS.Spacing.xs)
                        .padding(.bottom, 2)

                    ForEach(Array(category.presets.enumerated()), id: \.offset) { presetOffset, request in
                        presetButton(
                            icon: Self.presetIcon(request.name),
                            label: request.name ?? "Optimize",
                            request: request,
                            index: categoryBase + presetOffset
                        )
                    }
                }
            }
        }
        .padding(.bottom, DS.Spacing.xs)
    }

    /// Icon for a catalogue preset, keyed by its display name. Icons are
    /// presentation metadata, so the mapping lives here rather than in
    /// `IntentPresets` (application layer). Prefix matching covers the
    /// parameterised names («Find focus (2 h)», «Late start (11:00)»);
    /// unknown presets fall back to a neutral glyph rather than hiding.
    static func presetIcon(_ name: String?) -> String {
        let name = name ?? ""
        if name.hasPrefix("Find focus") { return "brain.head.profile" }
        if name.hasPrefix("Late start") { return "moon.stars" }
        if name.hasPrefix("Short day") { return "clock.arrow.circlepath" }
        switch name {
        case "Organize day":                       return "wand.and.stars"
        case "Plan week":                          return "calendar"
        case "Schedule tasks":                     return "calendar.badge.plus"
        case IntentPresets.Name.pomodoroSession:   return "timer"
        case IntentPresets.Name.focusBurst:        return "flame"
        case "Deadline mode":                      return "exclamationmark.circle"
        case "Batch meetings":                     return "person.2"
        case "Buffer between meetings":            return "arrow.left.and.right"
        case "Low energy day":                     return "leaf"
        default:                                   return "circle.dotted"
        }
    }

    /// One plain sentence per preset: what the run will change. Keyed
    /// by display name like `presetIcon` — presentation copy, so it
    /// lives here rather than in `IntentPresets`. Every sentence says
    /// whether existing blocks move, because that is the question the
    /// preset names leave open. «Your blocks» = tasks and events
    /// created in Bubo; Apple Calendar events are never moved.
    static func presetSummary(_ name: String?) -> String? {
        let name = name ?? ""
        if name.hasPrefix("Find focus") { return "Adds one focus block in a free slot. Nothing else moves." }
        if name.hasPrefix("Late start") { return "Moves your blocks so nothing starts before this hour." }
        if name.hasPrefix("Short day") { return "Moves your blocks so nothing runs past this hour." }
        switch name {
        case "Organize day":
            return "Rearranges today\u{2019}s blocks and fits in unscheduled tasks."
        case "Plan week":
            return "Spreads unscheduled tasks over the next 7 days."
        case "Schedule tasks":
            return "Puts unscheduled tasks into today\u{2019}s free slots. Nothing else moves."
        case IntentPresets.Name.pomodoroSession:
            return "Adds a work-and-break session in a free slot."
        case IntentPresets.Name.focusBurst:
            return "Packs up to 4 related tasks into one Pomodoro session."
        case "Deadline mode":
            return "Reorders today\u{2019}s blocks so deadline work comes first."
        case "Batch meetings":
            return "Groups today\u{2019}s meetings created in Bubo back to back."
        case "Buffer between meetings":
            return "Leaves a break after each hour of today\u{2019}s blocks."
        case "Low energy day":
            return "Lighter day: a break every 45 min, lunch kept free."
        default:
            return nil
        }
    }

    // MARK: - Plan-today presets

    /// Six curated, outcome-named recipes — one per planner category
    /// (Planning, Focus, Deadlines, Meetings, and the week horizon), so
    /// a first-time user sees the planner's range at a glance without
    /// expanding the catalogue. The long tail (pomodoro, focus burst,
    /// low energy, late start, short day, buffers) lives one disclosure
    /// down in «All presets». Both paths go through the same
    /// `runRequest` pipeline so toast / undo / reasoning fire
    /// identically.
    @ViewBuilder
    private var planTodayPresets: some View {
        // Resolved once — the base walks the suggestion ranker.
        let planBase = planTodayRowBase
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Plan today")
                .padding(.horizontal, DS.Spacing.md)
                .padding(.top, DS.Spacing.xs)
                .padding(.bottom, DS.Spacing.xxs)

            ForEach(Array(Self.planTodayRows.enumerated()), id: \.offset) { offset, row in
                presetButton(
                    icon: row.icon,
                    label: row.label,
                    request: row.request,
                    index: planBase + offset
                )
            }
        }
        .padding(.bottom, DS.Spacing.xs)
    }

    @ViewBuilder
    private func presetButton(icon: String, label: String, request: OptimizationRequest, index: Int) -> some View {
        Button {
            Haptics.tap()
            runRequest(request)
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                Image(systemName: icon)
                    .font(DS.Typography.body(skin: skin))
                    .foregroundStyle(skin.accentColor)
                    .frame(width: 18)
                // Name + what it will do. A preset runs and applies on
                // one click, so the row has to say what changes before
                // the click — «Deadline mode» alone told the user
                // nothing about what would move.
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.subheadline.weight(.regular))
                        .foregroundStyle(skin.resolvedTextPrimary)
                    if let summary = Self.presetSummary(request.name) {
                        Text(summary)
                            .font(DS.Typography.caption(skin: skin))
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, DS.Spacing.xs)
            .padding(.horizontal, DS.Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(selectionWash(index))
        .onHover { if $0 { selectedIndex = index } }
        .id(Self.rowID(index))
        .help(Self.presetSummary(request.name) ?? label)
    }

    // MARK: - Suggestion Row

    private func suggestionRow(_ item: SmartSuggestion, index: Int) -> some View {
        let isSelected = index == selectedIndex
        let isTop = index == 0 && searchText.isEmpty

        return Button {
            runRequest(item.request)
        } label: {
            HStack(spacing: DS.Spacing.sm) {
                // Concrete preview for top suggestion
                VStack(alignment: .leading, spacing: isTop ? 2 : 1) {
                    Text(item.label)
                        .font(isTop ? .headline.weight(.semibold) : .subheadline.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(skin.resolvedTextPrimary)
                        .lineLimit(1)

                    if isTop, let preview = dryRunPreview {
                        Text(preview)
                            .font(.footnote)
                            .foregroundStyle(skin.accentColor.opacity(DS.Opacity.loudOverlay))
                            .lineLimit(1)
                    } else if let summary = Self.presetSummary(item.request.name) {
                        // No concrete preview — say in words what the
                        // run will change instead of leaving a bare name.
                        Text(summary)
                            .font(DS.Typography.caption(skin: skin))
                            .foregroundStyle(skin.resolvedTextSecondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer()

                // Power mode toggle (only on selected)
                if isSelected {
                    Button {
                        withAnimation(DS.Animation.quick) {
                            composedRequest = item.request
                            showPowerMode.toggle()
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextTertiary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("Customize this plan (\u{2325}E)")
                    .accessibilityLabel("Customize this plan")
                }
            }
            .padding(.vertical, isTop ? DS.Spacing.sm : DS.Spacing.xs)
            // md — one text axis with the preset rows and rubrics.
            .padding(.horizontal, DS.Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            // While Burnout Rescue is on screen its red card is the
            // surface's one dominant verb (§1) — the top suggestion's
            // resting accent wash steps back to selection-only so two
            // filled CTAs never stack.
            RoundedRectangle(cornerRadius: DS.Size.subtleCornerRadius)
                .fill(isTop && !shouldShowBurnoutRescue
                    ? skin.accentColor.opacity(isSelected ? DS.Opacity.strongFill : DS.Opacity.lightFill)
                    : (isSelected ? skin.accentColor.opacity(DS.Opacity.mediumFill) : .clear))
        )
        .onHover { if $0 { selectedIndex = index } }
        .id(Self.rowID(index))
    }

}
