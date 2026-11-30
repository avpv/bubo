import SwiftUI
import BuboDomain

// MARK: - Lifecycle
//
// `body`-companion pieces extracted to keep the body composition
// readable: the inline CommandPalette overlay, the hidden
// keyboard-shortcut buttons (⌘K always; ⌘N / ⇧⌘N twins off the
// `.list` route), the `onAppear` / `onDisappear` blocks, and the
// per-notification handlers consumed by the `.onReceive` chain.

extension MenuBarView {

    // MARK: - CommandPalette Overlay

    @ViewBuilder
    func commandPaletteOverlay() -> some View {
        if let context = screen.paletteContext {
            CommandPalette(
                optimizerService: optimizerService,
                reminderService: reminderService,
                agentService: agentService,
                seedEvent: context.seedEvent,
                seedTask: context.seedTask,
                seedSlotMinutes: context.seedSlotMinutes,
                seedSlotStart: context.seedSlotStart,
                seedSlotEnd: context.seedSlotEnd,
                seedPreset: context.seedRecipeId.flatMap { id in IntentPresets.all.first { $0.name == id } },
                onDismiss: {
                    withAnimation(DS.Animation.quick) { screen.paletteContext = nil }
                },
                onApplied: { request, undo in
                    screen.toastState.showSuccess(
                        "\(request.name ?? "Schedule") applied",
                        icon: "sparkles",
                        onUndo: undo
                    )
                },
                onOpenEvent: { event in
                    // Jump from the palette to the event detail. The
                    // palette dismiss happens in the row tap itself;
                    // we only flip screen.navigation here. The detail view's
                    // own back button returns to the list.
                    withAnimation(DS.Animation.quick) {
                        screen.paletteContext = nil
                        screen.navigation = .detail(event)
                    }
                }
            )
            // The Backlog card publishes `OptimizerBottomKey`
            // (see its `.background(GeometryReader…)` modifier),
            // so `optimizerBottomY` reflects the card's bottom
            // edge. Fallback minimum (≈ WorldClock + filter bar
            // height) preserves a sensible position before the
            // first preference reading lands.
            .padding(.top, max(120, screen.optimizerBottomY))
            .transition(.opacity)
            .zIndex(10)
        }
    }

    // MARK: - Hidden Keyboard Shortcuts

    @ViewBuilder
    func keyboardShortcutsLayer() -> some View {
        // ⌘K: toggle command palette. Lives outside the palette so it
        // can be triggered from any list state.
        Button("") {
            Haptics.tap()
            withAnimation(DS.Animation.quick) {
                if screen.paletteContext == nil {
                    screen.paletteContext = MenuBarPaletteContext()
                } else {
                    screen.paletteContext = nil
                }
            }
        }
        .keyboardShortcut("k", modifiers: .command)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)

        // ⌘N / ⇧⌘N off the list route. On `.list` both chords are
        // owned by the footer (`FooterActions`): ⌘N by the «New Event»
        // split button, ⇧⌘N by its «Quick Add…» menu item (where the
        // menu can display it). The footer only mounts on `.list`, so
        // these hidden twins keep the shortcuts alive from every other
        // screen — each registered only while its footer owner isn't,
        // so a chord never has two claimants.
        if screen.navigation != .list {
            // ⌘N: the New Event form, from anywhere. Guarded so a
            // repeat press while an event form is already open doesn't
            // reset a half-filled draft.
            Button("") {
                if case .addEvent = screen.navigation { return }
                Haptics.tap()
                screen.navigation = .addEvent()
            }
            .keyboardShortcut("n", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)

            // ⇧⌘N: the task Quick Add anchored on the footer's primary
            // «New Event» button (REDESIGN.md R3 — the old Backlog-chip
            // capture popover left with the chip rail). Routes to
            // `.list` first, then flips the presentation flag one
            // runloop tick later — presenting a popover in the same
            // render pass that mounts its anchor is exactly the macOS
            // flake the deferred-focus trick in the capture views works
            // around.
            Button("") {
                Haptics.tap()
                screen.navigation = .list
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(50))
                    screen.showingQuickAdd = true
                }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    // MARK: - Appear / Disappear

    func handleAppear() {
        // Refresh permission snapshots every time the popover surfaces
        // — covers the case where the user granted access via System
        // Settings while we were closed. Cheap, idempotent, and
        // independent of the one-shot `hasStartedSync` guard below.
        screen.refreshPermissionSnapshots()

        // Drain any ⇧↩ quick-capture prefill that was buffered while
        // this view wasn't in the tree. The bridge clears itself on
        // read, so a hot popover (notification path) and a cold
        // popover (this path) never both navigate.
        if let pending = QuickCaptureBridge.shared.take() {
            let (title, minutes) = BacklogTitleParser.parse(pending)
            screen.navigation = .newTask(prefillTitle: title, prefillDuration: minutes)
        }

        // AutoDefer runs once per calendar day. Calling on every
        // popover open is cheap (the service early-exits when
        // `lastRunDate` is today) and covers the «opened a fresh
        // morning» case automatically.
        runAutoDeferIfNeeded()
        scheduleDayRolloverTimerIfNeeded()

        // Every open re-reads the calendar unless a sync landed in the
        // last few seconds — the periodic timer alone left the list up
        // to a full sync interval behind what Calendar.app shows.
        reminderService.syncIfOlder(than: 10)

        // Sync itself starts at launch (`BuboApp.init`), not here: a
        // popover the user has not opened yet must not mean no events,
        // no badge and no meeting alerts.
        guard !screen.hasStartedSync else { return }
        screen.hasStartedSync = true
        if let backlog = optimizerService.backlogService {
            optimizerService.setup(reminderService: reminderService, backlogService: backlog)
        } else {
            assertionFailure("BacklogService should be set in App.init")
        }
        Task {
            try? await Task.sleep(for: .seconds(5)) // wait for sync
            await optimizerService.runWeekMockSimulator(reminderService: reminderService)
        }
        // Escalate the «Syncing calendars…» panel to a long-running
        // hint after 3 s. If data arrives sooner, the panel disappears
        // via `initialSyncDataArrived` and the user never sees the
        // «taking long» copy.
        Task { @MainActor [screen] in
            try? await Task.sleep(for: .seconds(3))
            screen.initialSyncTimeoutFired = true
        }
    }

    func handleDisappear() {
        // Tear down the day-rollover timer so we don't leak it when
        // the popover is dismissed. `onAppear` re-arms the timer on
        // the next open if the day hasn't yet rolled.
        screen.dayRolloverTimer?.invalidate()
        screen.dayRolloverTimer = nil
    }

    // MARK: - Notification Handlers

    /// Latch on the first non-empty event list — we treat that as
    /// «sync produced something», which is enough to drop the syncing
    /// panel. We don't unlatch when events go back to empty later
    /// (e.g. user filters everything out); one-shot per app launch.
    func handleEventListIsEmptyChange(_ isEmpty: Bool) {
        if !isEmpty { screen.initialSyncDataArrived = true }
    }

    /// Backlog mutated → kick a fresh shadowProposal compute so the
    /// per-task ghost-slots / SmartActions delta hints stay current.
    /// `previewRequest` is fire-and-cancel: back-to-back edits collapse
    /// to one run on the latest state.
    func handleBacklogTaskCountChange() {
        optimizerService.previewRequest(.scheduleBacklog, reminderService: reminderService)
    }

    /// Trust the grant result if the service posted one — the static
    /// EKEventStore query can still return `.notDetermined` for a
    /// moment after the continuation resolves, leaving the banner
    /// stuck even though access was granted.
    func handleCalendarAuthChange(_ note: Notification) {
        if let granted = note.userInfo?["granted"] as? Bool {
            if screen.calendarHasAccess != granted { screen.calendarHasAccess = granted }
        } else {
            screen.refreshPermissionSnapshots()
        }
    }

    func handleRemindersAuthChange(_ note: Notification) {
        if let granted = note.userInfo?["granted"] as? Bool {
            if screen.remindersHasAccess != granted { screen.remindersHasAccess = granted }
        } else {
            screen.refreshPermissionSnapshots()
        }
    }

    func handleImportedTasks(_ notification: Notification) {
        guard let count = notification.object as? Int, count > 0 else { return }
        let noun = count == 1 ? "task" : "tasks"
        screen.toastState.showInfo("Imported \(count)\u{00A0}\(noun) from Reminders", icon: "checklist")
    }

    /// J5: text captured via the global hotkey lands here. Commits
    /// through `handleQuickAddTask` — the same path as the in-popover
    /// Quick Add (⇧⌘N) — so «Write report 30m» parses to the same
    /// (title, duration) on every one-line capture surface, exactly
    /// what `QuickCaptureView`'s live preview promised. Trimming /
    /// empty gating already happened in `QuickCaptureView.commit`.
    func handleCapturedBacklogTask(_ notification: Notification) {
        guard let text = notification.userInfo?["text"] as? String else { return }
        let (title, minutes) = BacklogTitleParser.parse(text)
        handleQuickAddTask(title, explicitMinutes: minutes)
    }

    /// ⇧↩ from quick-capture: route to the compact creation form
    /// pre-filled with the typed text (trailing duration parsed out,
    /// same as the ⇧↩ path inside the Quick Add popover). The prefill
    /// was also dropped into `QuickCaptureBridge.shared` so a
    /// closed-popover race still lands the user on the form via
    /// `.onAppear`.
    func handleCapturedBacklogTaskWithDetails(_ notification: Notification) {
        guard let text = notification.userInfo?["text"] as? String else { return }
        // Drain the bridge slot too — the notification path beat the
        // .onAppear consumer to it, and we don't want a duplicate
        // screen.navigation when the popover finishes opening.
        _ = QuickCaptureBridge.shared.take()
        let (title, minutes) = BacklogTitleParser.parse(text)
        screen.navigation = .newTask(prefillTitle: title, prefillDuration: minutes)
    }

    /// Fires only for user-initiated completions in Bubo (the external-
    /// mirror path uses `silentlyComplete`, which bypasses this).
    func handleTaskCompletedNotification(_ notification: Notification) {
        guard let taskId = notification.object as? String else { return }
        let title = optimizerService.backlogService?
            .tasks.first(where: { $0.id == taskId })?.title
        let message = title.map { "\u{201C}\($0)\u{201D} marked done" } ?? "Marked done"
        screen.toastState.showSuccess(message, icon: "checkmark.circle.fill")
    }
}

// MARK: - Auto Defer
//
// The day-rollover timer (kept on the screen model) and the once-per-day
// backlog deferral pass, both wired from `handleAppear` above. Grouped
// here because they are a single lifecycle concern.

extension MenuBarView {

    /// Schedule a one-shot Timer that fires ~1 minute past midnight to
    /// re-run AutoDefer for users who leave the popover open overnight.
    /// `runAutoDeferIfNeeded` is the only consumer; the timer reschedules
    /// itself to the next midnight after each fire.
    ///
    /// Idempotent — calling twice doesn't stack timers; the second call
    /// drops out because `screen.dayRolloverTimer != nil`. Cleared by
    /// `onDisappear` so a popover dismissal doesn't leak it.
    @MainActor
    func scheduleDayRolloverTimerIfNeeded() {
        guard screen.dayRolloverTimer == nil else { return }
        scheduleNextDayRollover()
    }

    @MainActor
    func scheduleNextDayRollover() {
        let cal = Calendar.current
        let now = Date()
        let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        // Sleep ~60s past midnight so we cross the boundary cleanly,
        // not at the exact second of rollover (where small clock drift
        // could land us back on the previous day).
        let fireDate = startOfTomorrow.addingTimeInterval(60)
        let interval = max(60, fireDate.timeIntervalSinceNow)

        screen.dayRolloverTimer?.invalidate()
        screen.dayRolloverTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { _ in
            // Hop to the main actor — Timer callbacks land on the run
            // loop's actor (typically not @MainActor).
            Task { @MainActor in
                runAutoDeferIfNeeded()
                // Reschedule for the next day. Recursive call is safe:
                // each iteration creates one timer; the prior is
                // invalidated by `screen.dayRolloverTimer?.invalidate()` above.
                scheduleNextDayRollover()
            }
        }
    }

    /// Run the once-per-day backlog deferral pass. Wired from `onAppear`
    /// so every popover open during a fresh calendar day catches up the
    /// overdue tasks; the service itself early-exits when today's run
    /// already happened.
    @MainActor
    func runAutoDeferIfNeeded() {
        guard let backlog = optimizerService.backlogService else { return }
        optimizerService.pruneStaleEventConstraints(reminderService: reminderService)

        let service = AutoDeferService(backlogService: backlog)
        let report = service.runIfNeeded()

        guard report.count > 0 else { return }
        let headline = report.count == 1
            ? "1 overdue task moved to tomorrow"
            : "\(report.count) overdue tasks moved to tomorrow"
        screen.toastState.showSuccess(headline, icon: "arrow.uturn.backward") {
            Task { await report.undo() }
        }
    }
}
