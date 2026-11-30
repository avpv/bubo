import SwiftUI
import BuboOptimizer

// MARK: - Command Palette: Status, Applied, Failed views
//
// Result surfaces after a run completes (success or error).
// Extracted from CommandPalette.swift.

extension CommandPalette {

    // MARK: - Status Views

    func statusView(_ label: String, intentName: String?) -> some View {
        VStack(spacing: DS.Spacing.sm) {
            Image(systemName: "hourglass")
                .font(.title3)
                .foregroundStyle(skin.accentColor)
                .symbolEffect(.pulse, isActive: true)
            if let intentName, !intentName.isEmpty {
                Text(intentName)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            Text(label)
                .font(.subheadline.weight(.regular))
                .foregroundStyle(skin.resolvedTextSecondary)

            Button("Cancel") { cancelWorking() }
                .buttonStyle(.action(role: .secondary, size: .compact))
                .padding(.top, DS.Spacing.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.xxl)
    }

    func cancelWorking() {
        workingTask?.cancel()
        workingTask = nil
        Haptics.tap()
        withAnimation(DS.Animation.quick) { phase = .picking }
    }

    func appliedView(_ events: [EventInfo], resolutions: [ActionableResolution]) -> some View {
        VStack(spacing: DS.Spacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(skin.resolvedSuccessColor)
            ForEach(events) { info in
                HStack(spacing: DS.Spacing.xs) {
                    Text(info.title).font(.subheadline.weight(.regular))
                    Text(info.timeRange).font(.subheadline.monospacedDigit()).foregroundStyle(skin.accentColor)
                }
            }
            // The list above is capped at three rows — say how many
            // more were placed so «3 shown» is not read as «3 planned».
            if let total = optimizerService.lastAppliedRequest?.taskCount, total > events.count {
                Text("+\(total - events.count) more")
                    .font(DS.Typography.machineHint)
                    .foregroundStyle(skin.resolvedTextTertiary)
            }
            if let notice = appliedNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(skin.resolvedTextTertiary)
            }
            
            if !resolutions.isEmpty {
                VStack(spacing: DS.Spacing.xs) {
                    ForEach(resolutions) { res in
                        Button(res.title) {
                            var newReq = lastExecutedRequest ?? composedRequest ?? OptimizationRequest()
                            newReq.merge(res.modifier)
                            runRequest(newReq)
                        }
                        .buttonStyle(.action(role: .secondary, size: .compact))
                    }
                }
                .padding(.top, DS.Spacing.sm)
            }

            Button("Undo") {
                optimizerService.undoLast(reminderService: reminderService)
                let resolutions = [
                    ActionableResolution(title: "More room between blocks", modifier: OptimizationRequest(.addBuffer(minutes: 15))),
                    ActionableResolution(title: "Nothing after 18:00", modifier: OptimizationRequest(.noEventsAfter(hour: 18))),
                    ActionableResolution(title: "Plan tomorrow instead", modifier: OptimizationRequest(.horizon(.tomorrow)))
                ]
                withAnimation(DS.Animation.quick) {
                    phase = .undone(resolutions: resolutions)
                }
            }
            .buttonStyle(.action(role: .secondary, size: .compact))
            .padding(.top, DS.Spacing.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.xl)
    }

    /// Neutral «you undid it» screen: same layout as the failure view,
    /// without its warning glyph and tone — undoing is the user's own
    /// choice, not something that went wrong.
    func undoneView(resolutions: [ActionableResolution]) -> some View {
        failedView(
            "Undone. Your schedule is back as it was.",
            resolutions: resolutions,
            isUndo: true
        )
    }

    func failedView(_ message: String, resolutions: [ActionableResolution], isUndo: Bool = false) -> some View {
        VStack(spacing: DS.Spacing.md) {
            Image(systemName: isUndo ? "arrow.uturn.backward.circle" : "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(isUndo ? skin.resolvedTextSecondary : skin.resolvedWarningColor)
            Text(message)
                .font(.subheadline.weight(.regular))
                .multilineTextAlignment(.center)
                // Explanations run to two or three lines — wrap inside
                // the card instead of truncating at its edge (§10).
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DS.Spacing.lg)
            
            if !resolutions.isEmpty {
                VStack(spacing: DS.Spacing.xs) {
                    if isUndo {
                        Text("Try again with a change:")
                            .font(.footnote)
                            .foregroundStyle(skin.resolvedTextSecondary)
                    }
                    ForEach(resolutions) { res in
                        Button(res.title) {
                            var newReq = lastExecutedRequest ?? composedRequest ?? OptimizationRequest()
                            newReq.merge(res.modifier)
                            runRequest(newReq)
                        }
                        .buttonStyle(.action(role: .secondary, size: .compact))
                    }
                }
                .padding(.top, DS.Spacing.sm)
            }

            HStack(spacing: DS.Spacing.sm) {
                Button("Back") {
                    withAnimation(DS.Animation.quick) { phase = .picking }
                }
                .font(.footnote.weight(.regular))
                .foregroundStyle(skin.accentColor)
                .buttonStyle(.plain)
                
                Button("Close") { onDismiss() }
                    .font(.footnote.weight(.regular))
                    .foregroundStyle(skin.resolvedTextSecondary)
                    .buttonStyle(.plain)
            }
            .padding(.top, resolutions.isEmpty ? 0 : DS.Spacing.sm)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Spacing.xxl)
    }

}
