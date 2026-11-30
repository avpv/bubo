import SwiftUI
import BuboDomain

// MARK: - Optimizer Settings Tab

/// Native grouped Form — same Settings.app vocabulary as `GeneralTabView`.
/// `DelegationContractView` and `OptimizerInsightsView` draw their own
/// grouped surfaces, so they sit on clear row backgrounds instead of
/// being boxed a second time (PRINCIPLES §2 — no boxes-in-boxes).
struct OptimizerTabView: View {
    @Environment(ReminderSettings.self) var settings
    @Environment(OptimizerService.self) var optimizerService
    @Environment(\.activeSkin) private var skin

    /// Canonical steps for the default-duration picker. Four round values
    /// that cover the common task shapes — quick hit, half-hour, hour,
    /// focus block — without overwhelming the picker.
    private let defaultDurationChoices: [Int] = [15, 30, 60, 90]

    /// Resetting learned preferences is irreversible — confirmed first
    /// (HIG: confirm destructive actions that can't be undone).
    @State private var confirmingLearningReset = false

    /// Legal lunch-end hours: strictly after the start, up to 23:00.
    private var lunchEndChoices: [Int] {
        let start = min(22, max(0, optimizerService.optimizer.preferences.lunchWindowStart))
        return Array((start + 1)...23)
    }

    /// Repairs a stored lunch window whose end is not after its start
    /// (older builds allowed it), so the end picker always has a
    /// matching option instead of rendering blank.
    private func normalizeLunchWindow() {
        let prefs = optimizerService.optimizer.preferences
        let start = min(22, max(0, prefs.lunchWindowStart))
        let end = min(23, max(start + 1, prefs.lunchWindowEnd))
        guard start != prefs.lunchWindowStart || end != prefs.lunchWindowEnd else { return }
        optimizerService.optimizer.preferences.lunchWindowStart = start
        optimizerService.optimizer.preferences.lunchWindowEnd = end
        optimizerService.savePreferences()
    }

    var body: some View {
        @Bindable var service = optimizerService

        Form {
            Section {
                // Ranges mirror the service's invariants (start 0…22,
                // end 1…23) so the picker can't even offer a value the
                // didSet clamp would bounce — a start of 23:00 has no
                // legal end, and an end of 0:00 has no legal start.
                Picker("Start", selection: $service.workingHoursStart) {
                    ForEach(0...22, id: \.self) { hour in
                        Text(DS.hourLabel(hour)).tag(hour)
                    }
                }
                Picker("End", selection: $service.workingHoursEnd) {
                    // Only hours after the start — the service would
                    // bounce anything else anyway.
                    ForEach(Array((min(22, service.workingHoursStart) + 1)...23), id: \.self) { hour in
                        Text(DS.hourLabel(hour)).tag(hour)
                    }
                }
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Text("Working days")
                    WorkingDaysPicker(selection: $service.workingDays)
                }
            } header: {
                Text("Working Hours")
            } footer: {
                Text("The default for every day — planning surfaces, today's plan, and the capacity ring on the Tasks list all read this window. Dragging a boundary handle on the timeline adjusts that one day only; this default stays.")
            }

            Section {
                Picker("Default duration", selection: $service.defaultTaskDurationMinutes) {
                    ForEach(defaultDurationChoices, id: \.self) { minutes in
                        Text(DS.formatMinutes(minutes)).tag(minutes)
                    }
                }
            } header: {
                Text("New Tasks")
            } footer: {
                Text("Used when a task is added without a duration suffix (e.g. \u{201C}write report 30m\u{201D}).")
            }

            Section {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        Text("Peak energy hours")
                        Text("When you're most productive — pick one or more")
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextSecondary)
                    }
                    PeakEnergyHoursPicker(
                        selection: Binding(
                            get: { optimizerService.optimizer.preferences.peakEnergyHours },
                            set: { newSet in
                                optimizerService.optimizer.preferences.peakEnergyHours = newSet
                                optimizerService.savePreferences()
                            }
                        )
                    )
                }

                HStack {
                    VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                        Text("Lunch window")
                        Text("Keep this time free for lunch")
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextSecondary)
                    }
                    Spacer()
                    HStack(spacing: DS.Spacing.sm) {
                        Picker("Lunch window start", selection: Binding(
                            get: { optimizerService.optimizer.preferences.lunchWindowStart },
                            set: { newStart in
                                // Keep end > start: moving the start past
                                // the end drags the end along one hour.
                                optimizerService.optimizer.preferences.lunchWindowStart = newStart
                                if optimizerService.optimizer.preferences.lunchWindowEnd <= newStart {
                                    optimizerService.optimizer.preferences.lunchWindowEnd = newStart + 1
                                }
                                optimizerService.savePreferences()
                            }
                        )) {
                            ForEach(0...22, id: \.self) { h in
                                Text(DS.hourLabel(h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .frame(minWidth: 90)
                        Text("\u{2013}")
                            .foregroundStyle(skin.resolvedTextSecondary)
                        Picker("Lunch window end", selection: Binding(
                            get: { optimizerService.optimizer.preferences.lunchWindowEnd },
                            set: { optimizerService.optimizer.preferences.lunchWindowEnd = $0; optimizerService.savePreferences() }
                        )) {
                            // Only hours after the start are offered —
                            // an end at or before the start can't be picked.
                            ForEach(lunchEndChoices, id: \.self) { h in
                                Text(DS.hourLabel(h)).tag(h)
                            }
                        }
                        .labelsHidden()
                        .frame(minWidth: 90)
                    }
                }
            } header: {
                Text("Your Day")
            }

            Section {
                LabeledContent("Feedback collected") {
                    let feedbackCount = optimizerService.optimizer.preferenceLearner.feedbackHistory.count
                    Text(feedbackCount == 1 ? "1 action" : "\(feedbackCount) actions")
                        .monospacedDigit()
                }

                Button("Reset Learned Preferences\u{2026}", role: .destructive) {
                    confirmingLearningReset = true
                }
                .disabled(optimizerService.optimizer.preferenceLearner.feedbackHistory.isEmpty)
                .confirmationDialog(
                    "Reset learned preferences?",
                    isPresented: $confirmingLearningReset,
                    titleVisibility: .visible
                ) {
                    Button("Reset", role: .destructive) {
                        optimizerService.optimizer.preferenceLearner.reset()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Bubo forgets what it learned from your accepted and rejected plans. This can\u{2019}t be undone.")
                }
            } header: {
                Text("Learning")
            } footer: {
                Text("Bubo tunes its suggestions from the plans you keep, move, or undo.")
            }

            // Reading matter sits BELOW the controls: the settings
            // people open this pane to change (hours, days, lunch,
            // durations) used to start under two screens of prose.
            // Track record first, then the standing promise.
            Section {
                OptimizerInsightsView()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }

            Section {
                DelegationContractView()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: normalizeLunchWindow)
    }
}
