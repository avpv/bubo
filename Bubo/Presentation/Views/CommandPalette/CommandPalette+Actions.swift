import SwiftUI
import BuboOptimizer

// MARK: - Command Palette: Actions
//
// handleSubmit / runRequest pipeline + keyboard shortcuts wiring.
// Extracted from CommandPalette.swift.

extension CommandPalette {

    // MARK: - Actions

    func handleSubmit() {
        if let composed = composedRequest, showPowerMode {
            runRequest(composed)
        } else if let row = selectedRow {
            // ↩ activates whatever row the cursor is on — suggestion,
            // event result, or catalogue preset.
            switch row {
            case .suggestion(let item):
                runRequest(item.request)
            case .event(let event):
                Haptics.tap()
                onOpenEvent?(event)
                onDismiss()
            case .preset(_, let request):
                runRequest(request)
            }
        } else if !searchText.isEmpty {
            askAI(searchText)
        }
    }

    func runRequest(_ request: OptimizationRequest) {
        if IntentConflictDetector.hasErrors(request.intents) {
            conflicts = IntentConflictDetector.analyze(request.intents)
            showPowerMode = true
            composedRequest = request
            return
        }

        Haptics.tap()
        var working = request
        if let seedEvent { working = working.withEventContext(seedEvent) }
        lastExecutedRequest = request

        let label = working.findSlotOnly ? "Scheduling\u{2026}" : "Optimizing\u{2026}"
        phase = .working(label, intentName: working.name)

        workingTask?.cancel()
        workingTask = Task {
            let result = await optimizerService.executeRequest(working, reminderService: reminderService)
            if Task.isCancelled { return }
            await MainActor.run {
                workingTask = nil
                switch result {
                case .success, .partialSuccess:
                    guard !optimizerService.scenarios.isEmpty else {
                        phase = .failed(message: "Couldn\u{2019}t find a schedule that fits. Try a different preset.", resolutions: [])
                        return
                    }
                    optimizerService.applyScenario(at: 0, to: reminderService)
                    let fmt = DS.timeFormatter
                    let scenario = optimizerService.scenarios[0]
                    let infos = scenario.activeGenes.prefix(3).map { g in
                        EventInfo(id: g.eventId, title: g.title,
                                  timeRange: "\(fmt.string(from: g.startTime))–\(fmt.string(from: g.endTime))")
                    }
                    let resList: [ActionableResolution]
                    if case .partialSuccess(_, let warnings, let resolutions) = result {
                        appliedNotice = warnings.first
                        resList = resolutions
                    } else {
                        resList = []
                    }
                    phase = .applied(infos, resolutions: resList)
                    onApplied(request) { optimizerService.undoLast(reminderService: reminderService) }
                    Task { @MainActor in
                        if resList.isEmpty {
                            try? await Task.sleep(for: .seconds(3))
                            if case .applied = phase {
                                onDismiss()
                            }
                        }
                    }
                case .noEventsToOptimize:
                    // Say why nothing happened. «Add tasks first» was
                    // wrong whenever the backlog had tasks but the preset
                    // only rearranges existing blocks — and never told
                    // the user that Apple Calendar events are fixed.
                    let hasTasks = !(optimizerService.backlogService?.schedulable.isEmpty ?? true)
                    let usesBacklog = working.intents.contains { intent in
                        switch intent {
                        case .includeBacklog, .includeBacklogTasks, .findSlotsForBacklog: return true
                        default: return false
                        }
                    }
                    if hasTasks, usesBacklog {
                        // Tasks exist and the plan wanted them, so the
                        // day simply has no room left.
                        phase = .failed(
                            message: "No free time left today for your tasks.",
                            resolutions: [ActionableResolution(
                                title: "Plan tomorrow instead",
                                modifier: OptimizationRequest(.horizon(.tomorrow))
                            )]
                        )
                    } else if hasTasks {
                        phase = .failed(
                            message: "Nothing to rearrange. This plan only moves blocks created in Bubo \u{2014} Apple Calendar events stay where they are.",
                            resolutions: [ActionableResolution(
                                title: "Include unscheduled tasks",
                                modifier: OptimizationRequest(.includeBacklog)
                            )]
                        )
                    } else {
                        phase = .failed(
                            message: "Nothing to plan yet. Add a task first \u{2014} Apple Calendar events stay where they are.",
                            resolutions: []
                        )
                    }
                case .infeasible(let reason, _, let resolutions):
                    phase = .failed(message: reason, resolutions: resolutions)
                }
            }
        }
    }

    func askAI(_ prompt: String) {
        guard agentService.isConfigured else {
            phase = .failed(message: "The assistant needs an API key. Add one in Settings \u{2192} Assistant.", resolutions: [])
            return
        }
        Haptics.tap()
        phase = .working("Thinking\u{2026}", intentName: prompt)
        workingTask?.cancel()
        workingTask = Task {
            let result = await agentService.generateRequest(from: prompt)
            if Task.isCancelled { return }
            await MainActor.run {
                workingTask = nil
                switch result {
                case .success(let req): runRequest(req)
                case .failure(let err): phase = .failed(message: err.localizedDescription, resolutions: [])
                }
            }
        }
    }

    /// Narrow working hours to the hour boundaries of the seeded slot.
    func pinToSlot(_ request: inout OptimizationRequest) {
        guard let s = seedSlotStart, let e = seedSlotEnd else { return }
        let cal = Calendar.current
        let startHour = cal.component(.hour, from: s)
        let endHour = min(cal.component(.hour, from: e) + (cal.component(.minute, from: e) > 0 ? 1 : 0), 24)
        request.add(.workingHours(start: startHour, end: max(endHour, startHour + 1)))
    }

    func refreshPreview() {
        dryRunTask?.cancel()
        guard let top = visibleItems.first else { return }
        guard top.request.isCreative || top.request.findSlotOnly else { return }
        dryRunTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            var w = top.request; w.speed = .quick; w.maxScenarios = 1
            let genes = await optimizerService.executeDryRun(w, reminderService: reminderService)
            guard !Task.isCancelled else { return }
            if let genes, !genes.isEmpty {
                let fmt = DS.timeFormatter
                dryRunPreview = genes.prefix(2).map {
                    "\($0.title) \(fmt.string(from: $0.startTime))–\(fmt.string(from: $0.endTime))"
                }.joined(separator: " · ")
            }
        }
    }

    func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: DS.Spacing.xs) {
            // The keyboard glyph chip uses `DS.Typography.machineHint`
            // (the canonical voice for keyboard cues across the app —
            // see SmartActions calm-state ⌘K hint). Same font in both
            // surfaces means a user who learned the look in SmartActions
            // recognises it instantly here.
            Text(key)
                .font(DS.Typography.machineHint)
                .foregroundStyle(skin.resolvedTextSecondary)
                .fixedSize()
                .padding(.horizontal, DS.Spacing.xs)
                .padding(.vertical, DS.Spacing.xxs)
                .background(RoundedRectangle(cornerRadius: DS.Spacing.xs).strokeBorder(skin.resolvedTextTertiary.opacity(DS.Opacity.softAccent), lineWidth: DS.Border.thin))
            // A long selected-row label («Reschedule “Quarterly
            // planning review”») truncates instead of wrapping the
            // footer onto two lines (§10).
            Text(label)
                .font(.footnote)
                .foregroundStyle(skin.resolvedTextTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    // MARK: - Keyboard

    @ViewBuilder
    var shortcuts: some View {
        Group {
            Button("Power mode") {
                withAnimation(DS.Animation.quick) {
                    // ⌥E customises the row under the cursor (falling
                    // back to the top suggestion when the cursor is on
                    // an event, which has no plan to customise).
                    if !showPowerMode {
                        switch selectedRow {
                        case .suggestion(let item)?:
                            composedRequest = item.request
                        case .preset(_, let request)?:
                            composedRequest = request
                        default:
                            if let top = visibleItems.first {
                                composedRequest = top.request
                            }
                        }
                    }
                    showPowerMode.toggle()
                }
            }
            .keyboardShortcut("e", modifiers: .option)
            Button("Close") { onDismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}
