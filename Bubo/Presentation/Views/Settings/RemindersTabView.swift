import SwiftUI
import BuboDomain

/// Native grouped Form — same Settings.app vocabulary as `GeneralTabView`
/// (see its doc comment for the rationale). Replaces the custom
/// `SettingsPlatter` cards in a `ScrollView { VStack }` (DESIGN_REVIEW /
/// HIG_COMPLIANCE: full-width bordered cards stop communicating grouping;
/// hierarchy comes from native sections, not boxes-in-boxes).
struct RemindersTabView: View {
    @Environment(ReminderSettings.self) var settings
    @Environment(SettingsViewModel.self) var viewModel
    @Environment(\.activeSkin) private var skin

    var body: some View {
        @Bindable var settings = settings
        @Bindable var viewModel = viewModel

        Form {
            Section {
                ForEach($settings.intervals) { $interval in
                    HStack {
                        Toggle(isOn: $interval.isEnabled) {
                            Text("\(interval.displayText) before the event")
                        }

                        Spacer()

                        Button(role: .destructive) {
                            settings.intervals.removeAll { $0.id == interval.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete \(interval.displayText) reminder")
                        .help("Delete reminder")
                    }
                }

                HStack(spacing: DS.Spacing.sm) {
                    Text("Add: \(viewModel.newIntervalMinutes)\u{00A0}min")
                        .frame(minWidth: 100, alignment: .leading)
                        .monospacedDigit()

                    Stepper("Reminder interval minutes", value: $viewModel.newIntervalMinutes, in: 1...120)
                        .labelsHidden()

                    Spacer()

                    // No default-action binding: Return in a settings
                    // pane must not silently stack reminders. A duplicate
                    // lead time would fire two identical alerts, so the
                    // verb disables instead of adding one.
                    Button("Add Reminder") {
                        settings.intervals.append(ReminderInterval(minutes: viewModel.newIntervalMinutes))
                        settings.intervals.sort { $0.minutes > $1.minutes }
                    }
                    .disabled(settings.intervals.contains { $0.minutes == viewModel.newIntervalMinutes })
                    .help(settings.intervals.contains { $0.minutes == viewModel.newIntervalMinutes }
                        ? "This reminder already exists"
                        : "Add a reminder this long before each event")
                }
            } header: {
                Text("Reminder Intervals")
            } footer: {
                if settings.intervals.isEmpty {
                    Text("No reminders \u{2014} Bubo won\u{2019}t alert you before events. Add at least one.")
                        .foregroundStyle(skin.resolvedWarningColor)
                }
            }

            Section {
                Toggle("Full-screen alert", isOn: $settings.showFullScreenAlert)
                Toggle("System notification", isOn: $settings.showSystemNotification)
            } header: {
                Text("Alert Types")
            } footer: {
                // The warning speaks only when it applies (PRINCIPLES §5:
                // a permanent caution is noise) and names the consequence.
                if !settings.showFullScreenAlert && !settings.showSystemNotification {
                    Text("Both types are off \u{2014} reminders won\u{2019}t be shown. Turn on at least one.")
                        .foregroundStyle(skin.resolvedWarningColor)
                } else {
                    Text("How a reminder appears when it fires.")
                }
            }

            Section {
                Toggle("Notify when an event is removed or rescheduled", isOn: $settings.notifyOnCalendarChanges)
            } header: {
                Text("Calendar Changes")
            } footer: {
                Text("Bubo tells you when an upcoming event disappears from your calendar or moves to another time \u{2014} for example when the organizer cancels it.")
            }
        }
        .formStyle(.grouped)
    }
}
