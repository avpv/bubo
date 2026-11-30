import SwiftUI
import BuboDomain

/// Reusable recurrence configuration picker for standard calendar recurrence.
struct RecurrencePickerView: View {
    @Environment(\.activeSkin) private var skin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var rule: RecurrenceRule?
    @Binding var eventDuration: Double
    let eventStartDate: Date

    // MARK: - Repeat mode (top-level choice)

    /// Top-level mode: none or a standard calendar frequency.
    private enum RepeatMode: Hashable {
        case none
        case standard(RecurrenceFrequency)
    }

    @State private var mode: RepeatMode = .none

    // MARK: - Standard recurrence state

    @State private var interval: Int = 1
    @State private var endChoice: EndChoice = .never
    @State private var endCount: Int = 10
    @State private var endDate: Date = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var selectedWeekdays: Set<Weekday> = []
    @State private var monthlyMode: MonthlyModeChoice = .dayOfMonth

    // MARK: - Enums

    private enum EndChoice: String, CaseIterable {
        case never = "Never"
        case afterCount = "After a number of times"
        case onDate = "On a date"
    }

    private enum MonthlyModeChoice: String, CaseIterable {
        case dayOfMonth = "Day of month"
        case weekdayPosition = "Weekday position"
        case lastWeekday = "Last weekday"
    }

    // MARK: - Computed helpers

    private var startDayOfMonth: Int {
        Calendar.current.component(.day, from: eventStartDate)
    }

    private var startWeekdayOrdinal: Int {
        Calendar.current.component(.weekdayOrdinal, from: eventStartDate)
    }

    private var startWeekday: Weekday? {
        let wd = Calendar.current.component(.weekday, from: eventStartDate)
        return Weekday.from(calendarWeekday: wd)
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            // Same rubric voice as every other form section (Color,
            // Details, Reminders) — this one alone wore a headline.
            SectionLabel(text: "Repeat")

            modePicker

            switch mode {
            case .none:
                EmptyView()
            case .standard(let freq):
                standardControls(freq)
            }
        }
        .onChange(of: mode) { syncToBinding() }
        .onChange(of: interval) { syncToBinding() }
        .onChange(of: endChoice) { syncToBinding() }
        .onChange(of: endCount) { syncToBinding() }
        .onChange(of: endDate) { syncToBinding() }
        .onChange(of: selectedWeekdays) { syncToBinding() }
        .onChange(of: monthlyMode) { syncToBinding() }
        .onAppear { loadFromBinding() }
    }

    // MARK: - Mode Picker

    private var modePicker: some View {
        // The «Repeat» rubric above is the label; a visible «Mode»
        // caption beside the menu named an implementation detail.
        Picker("Repeat", selection: $mode) {
            Text("Never").tag(RepeatMode.none)
            Divider()
            ForEach(RecurrenceFrequency.userVisible, id: \.self) { freq in
                Text("Every \(freq.label)").tag(RepeatMode.standard(freq))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.large)
        .frame(height: DS.Size.controlHeight)
    }

    // MARK: - Standard Recurrence Controls

    @ViewBuilder
    private func standardControls(_ freq: RecurrenceFrequency) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            // Interval
            Stepper(
                "Every \(interval) \(interval == 1 ? freq.singularUnit : freq.pluralUnit)",
                value: $interval, in: 1...99
            )

            // Weekly: weekday chips
            if freq == .weekly {
                weekdayChips
            }

            // Monthly: mode picker
            if freq == .monthly {
                monthlyModePicker
            }

            // End condition
            Picker("Ends", selection: $endChoice) {
                ForEach(EndChoice.allCases, id: \.self) { c in
                    Text(c.rawValue).tag(c)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.large)
            .frame(height: DS.Size.controlHeight)

            switch endChoice {
            case .never:
                EmptyView()
            case .afterCount:
                Stepper("After \(endCount) times", value: $endCount, in: 2...100)
            case .onDate:
                DatePicker("Until", selection: $endDate, in: eventStartDate..., displayedComponents: .date)
            }

            // Summary
            if let built = buildStandardRule(freq) {
                Label(built.displayText, systemImage: "repeat")
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextSecondary)
            }
        }
    }

    // MARK: - Weekly Weekday Chips

    private var weekdayChips: some View {
        FlowLayout(spacing: DS.Spacing.xs) {
            ForEach(Weekday.allCases, id: \.self) { day in
                WeekdayChip(
                    day: day,
                    isSelected: selectedWeekdays.contains(day),
                    action: {
                        if selectedWeekdays.contains(day) {
                            selectedWeekdays.remove(day)
                        } else {
                            selectedWeekdays.insert(day)
                        }
                    }
                )
            }
        }
    }

    // MARK: - Monthly Mode Picker

    private var monthlyModePicker: some View {
        // Label hidden: every option already starts with «On …».
        Picker("Monthly pattern", selection: $monthlyMode) {
            Text("On day \(startDayOfMonth)").tag(MonthlyModeChoice.dayOfMonth)
            if let wd = startWeekday {
                Text("On the \(DS.formatOrdinal(startWeekdayOrdinal)) \(wd.shortName)")
                    .tag(MonthlyModeChoice.weekdayPosition)
                Text("On the last \(wd.shortName)")
                    .tag(MonthlyModeChoice.lastWeekday)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .controlSize(.large)
        .frame(height: DS.Size.controlHeight)
    }

    // MARK: - Build Rules

    private func buildStandardRule(_ freq: RecurrenceFrequency) -> RecurrenceRule? {
        let end: RecurrenceEnd
        switch endChoice {
        case .never: end = .never
        case .afterCount: end = .afterCount(endCount)
        case .onDate: end = .untilDate(endDate)
        }
        let monthly: MonthlyMode?
        if freq == .monthly {
            switch monthlyMode {
            case .dayOfMonth:
                monthly = .dayOfMonth(startDayOfMonth)
            case .weekdayPosition:
                if let wd = startWeekday {
                    monthly = .weekdayPosition(ordinal: startWeekdayOrdinal, weekday: wd)
                } else {
                    monthly = .dayOfMonth(startDayOfMonth)
                }
            case .lastWeekday:
                if let wd = startWeekday {
                    monthly = .weekdayPosition(ordinal: -1, weekday: wd)
                } else {
                    monthly = .dayOfMonth(startDayOfMonth)
                }
            }
        } else {
            monthly = nil
        }
        return RecurrenceRule(
            frequency: freq,
            interval: interval,
            end: end,
            weekdays: freq == .weekly ? selectedWeekdays : [],
            monthlyMode: monthly
        )
    }

    // MARK: - Sync / Load

    private func syncToBinding() {
        switch mode {
        case .none:
            rule = nil
        case .standard(let freq):
            if freq != .weekly { selectedWeekdays.removeAll() }
            rule = buildStandardRule(freq)
        }
    }

    private func loadFromBinding() {
        guard let r = rule else {
            mode = .none
            return
        }

        // Standard recurrence
        mode = .standard(r.frequency)
        interval = r.interval
        selectedWeekdays = r.weekdays
        switch r.end {
        case .never: endChoice = .never
        case .afterCount(let c): endChoice = .afterCount; endCount = c
        case .untilDate(let d): endChoice = .onDate; endDate = d
        }
        if let m = r.monthlyMode {
            switch m {
            case .dayOfMonth: monthlyMode = .dayOfMonth
            case .weekdayPosition(let ordinal, _):
                monthlyMode = ordinal < 0 ? .lastWeekday : .weekdayPosition
            }
        }
    }
}

// MARK: - Weekday Chip

/// Picker cell on the shared `ChipButton` primitive — the same on/off
/// treatment as the duration, priority, and working-day cells. The
/// previous hand-rolled capsule used a solid accent fill no other
/// picker cell had.
private struct WeekdayChip: View {
    let day: Weekday
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        ChipButton(
            variant: isSelected ? .selected : .unselected,
            title: day.shortName
        ) {
            Haptics.tap()
            action()
        }
        .accessibilityLabel(day.fullName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// FlowLayout is defined in FlowLayout.swift
