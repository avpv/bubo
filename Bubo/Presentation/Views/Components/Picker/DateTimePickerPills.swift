import SwiftUI

struct DateTimePickerPills: View {
    @Binding var date: Date
    var range: PartialRangeFrom<Date>?

    @State private var showDatePopover = false
    @State private var showTimePopover = false
    @State private var isDateHovered = false
    @State private var isTimeHovered = false
    @Environment(\.activeSkin) private var skin

    private var pillAccent: Color {
        skin.isClassic ? DS.Colors.accent : skin.accentColor
    }

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            // Date Pill
            Button(action: { showDatePopover.toggle() }) {
                HStack(spacing: DS.Spacing.pillVertical) {
                    Image(systemName: "calendar")
                        .foregroundStyle(pillAccent)
                    Text(formattedDate)
                        .foregroundStyle(skin.resolvedTextPrimary)
                        // PRINCIPLES §10: a small fact never truncates.
                        // The pill used to pin the text to a fixed width
                        // and fade the overflow, so «Tomorrow» read
                        // «Tomorr» and every other date lost its tail.
                        // The label is now short by construction
                        // («Nov 30») and the pill hugs it; the fixed
                        // width survives only as a floor so «Today»
                        // doesn't make the pill collapse.
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: DS.Size.datePillWidth, alignment: .leading)
                }
                .padding(.horizontal, DS.Spacing.pillHorizontal)
                .frame(height: DS.Size.controlHeight)
                .skinPlatter(skin)
                .clipShape(RoundedRectangle(cornerRadius: DS.Size.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Size.cornerRadius, style: .continuous)
                        .strokeBorder(
                            isDateHovered ? pillAccent.opacity(DS.Opacity.tertiaryText) : skin.resolvedTextTertiary.opacity(DS.Opacity.lightFill),
                            lineWidth: DS.Border.thin
                        )
                )
                .shadow(
                    color: isDateHovered ? pillAccent.opacity(skin.hoverFillOpacity * 2.5) : skin.resolvedShadowColor,
                    radius: isDateHovered ? skin.hoverShadowRadius * 0.5 : skin.shadowRadius,
                    y: isDateHovered ? skin.hoverShadowY * 0.5 : skin.shadowY
                )
                .scaleEffect(isDateHovered ? 1.02 : 1.0)
                .animation(skin.resolvedMicroAnimation, value: isDateHovered)
            }
            .buttonStyle(.plain)
            .onHover { isDateHovered = $0 }
            // The pill shows a short form («Today», «Nov 30») — the
            // tooltip carries the full value, weekday and year included.
            .help(date.formatted(date: .complete, time: .omitted))
            .popover(isPresented: $showDatePopover, arrowEdge: .bottom) {
                DateSuggestionsPopover(date: $date, isPresented: $showDatePopover, range: range)
            }
            .accessibilityLabel("Date: \(formattedDate)")
            .accessibilityHint("Opens date picker")
            .layoutPriority(1)

            // Time Pill
            Button(action: { showTimePopover.toggle() }) {
                HStack(spacing: DS.Spacing.pillVertical) {
                    Image(systemName: "clock")
                        .foregroundStyle(pillAccent.opacity(DS.Opacity.accentMuted))
                    Text(formattedTime)
                        .font(.system(.body, design: .monospaced, weight: .regular))
                        .foregroundStyle(skin.resolvedTextPrimary)
                        .fixedSize(horizontal: true, vertical: false)
                        .lineLimit(1)
                }
                .padding(.horizontal, DS.Spacing.pillHorizontal)
                .frame(height: DS.Size.controlHeight)
                .skinPlatter(skin)
                .clipShape(RoundedRectangle(cornerRadius: DS.Size.cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Size.cornerRadius, style: .continuous)
                        .strokeBorder(
                            isTimeHovered ? pillAccent.opacity(DS.Opacity.tertiaryText) : skin.resolvedTextTertiary.opacity(DS.Opacity.lightFill),
                            lineWidth: DS.Border.thin
                        )
                )
                .shadow(
                    color: isTimeHovered ? pillAccent.opacity(skin.hoverFillOpacity * 2.5) : skin.resolvedShadowColor,
                    radius: isTimeHovered ? skin.hoverShadowRadius * 0.5 : skin.shadowRadius,
                    y: isTimeHovered ? skin.hoverShadowY * 0.5 : skin.shadowY
                )
                .scaleEffect(isTimeHovered ? 1.02 : 1.0)
                .animation(skin.resolvedMicroAnimation, value: isTimeHovered)
            }
            .buttonStyle(.plain)
            .onHover { isTimeHovered = $0 }
            .help("Change time")
            .accessibilityLabel("Time: \(formattedTime)")
            .accessibilityHint("Opens time picker")
            .popover(isPresented: $showTimePopover, arrowEdge: .bottom) {
                VStack(spacing: DS.Spacing.sm) {
                    SectionLabel(text: "Time")

                    if let range = range {
                        DatePicker("", selection: $date, in: range, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .datePickerStyle(.stepperField)
                    } else {
                        DatePicker("", selection: $date, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .datePickerStyle(.stepperField)
                    }

                    SkinSeparator()

                    let slots = nearestTimeSlots(around: date, count: 7, rangeStart: range?.lowerBound)
                    VStack(spacing: DS.Spacing.xs) {
                        ForEach(slots, id: \.self) { slot in
                            let isActive = Calendar.current.compare(slot, to: date, toGranularity: .minute) == .orderedSame
                            ChipButton(
                                variant: isActive ? .selected : .unselected,
                                fillsAvailableWidth: true,
                                title: formattedSlotTime(slot)
                            ) {
                                Haptics.tap()
                                date = slot
                            }
                            .accessibilityLabel(formattedSlotTime(slot))
                            .accessibilityAddTraits(isActive ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.sm)
                .fixedSize(horizontal: true, vertical: false)
            }
            .layoutPriority(1)
        }
    }
    
    private func nearestTimeSlots(around date: Date, count: Int, rangeStart: Date?) -> [Date] {
        let cal = Calendar.current
        let mins = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        let rounded = ((mins + 15) / 30) * 30 // round to nearest 30-min
        let half = count / 2

        var slots: [Date] = []
        for i in -half...(count - half - 1) {
            let slotMins = rounded + i * 30
            guard slotMins >= 0 && slotMins < 24 * 60 else { continue }
            if let d = cal.date(bySettingHour: slotMins / 60, minute: slotMins % 60, second: 0, of: date) {
                if let rangeStart, d < rangeStart { continue }
                slots.append(d)
            }
        }
        // Pad if we lost slots at boundaries
        if slots.count < count {
            let needed = count - slots.count
            if let first = slots.first {
                let firstMins = cal.component(.hour, from: first) * 60 + cal.component(.minute, from: first)
                // Try adding before
                for i in 1...needed {
                    let m = firstMins - i * 30
                    if m >= 0, let d = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date) {
                        if let rangeStart, d < rangeStart { continue }
                        slots.insert(d, at: 0)
                    }
                }
            }
            if slots.count < count, let last = slots.last {
                let lastMins = cal.component(.hour, from: last) * 60 + cal.component(.minute, from: last)
                for i in 1...(count - slots.count) {
                    let m = lastMins + i * 30
                    if m < 24 * 60, let d = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date) {
                        slots.append(d)
                    }
                }
            }
        }
        return Array(slots.prefix(count))
    }

    private func formattedSlotTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private var formattedDate: String {
        let formatter = DateFormatter()
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "Today"
        } else if cal.isDateInTomorrow(date) {
            return "Tomorrow"
        } else if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            // Same year: «Nov 30» — the year is noise, and the short
            // form is what lets the pill show the whole date.
            formatter.setLocalizedDateFormatFromTemplate("MMMd")
            return formatter.string(from: date)
        } else {
            formatter.dateStyle = .short
            return formatter.string(from: date)
        }
    }
    
    private var formattedTime: String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
