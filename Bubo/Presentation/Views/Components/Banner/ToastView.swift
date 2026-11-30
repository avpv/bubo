import SwiftUI

/// A toast message shown briefly after user actions.
struct ToastMessage: Equatable, Identifiable {
    let id = UUID()
    let icon: String
    let text: String
    let style: Style
    /// Optional undo action — when provided, toast shows an "Undo" button (HIG: Undo support).
    var onUndo: (() -> Void)?

    enum Style {
        case success, info, warning
    }

    func color(for skin: SkinDefinition) -> Color {
        switch style {
        case .success: return skin.resolvedSuccessColor
        case .info: return DS.Colors.info
        case .warning: return skin.resolvedWarningColor
        }
    }

    static func == (lhs: ToastMessage, rhs: ToastMessage) -> Bool {
        lhs.id == rhs.id
    }
}

/// Observable toast state manager.
@Observable
final class ToastState {
    var current: ToastMessage?
    private var dismissTask: DispatchWorkItem?

    /// How long a toast with this text stays up when the caller gives
    /// no explicit duration: 2.5 s floor, plus reading time past the
    /// first ~20 characters, capped at 8 s. A fixed 2.5 s cut long
    /// messages («Scheduled backlog · Planned 3 of 7 tasks») off before
    /// they could be read.
    static func readingDuration(for text: String) -> TimeInterval {
        let extra = Double(max(0, text.count - 20)) * 0.06
        return min(8.0, 2.5 + extra)
    }

    func show(_ message: ToastMessage, duration: TimeInterval? = nil) {
        Haptics.tap()
        let base = duration ?? Self.readingDuration(for: message.text)
        // Show undo toasts longer so users have time to react
        let effectiveDuration = message.onUndo != nil ? max(base, 6.0) : base
        withAnimation(DS.Animation.standard) {
            current = message
        }
        scheduleDismiss(after: effectiveDuration)
    }

    private func scheduleDismiss(after delay: TimeInterval) {
        dismissTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            withAnimation(DS.Animation.standard) {
                self?.current = nil
            }
        }
        dismissTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    /// Pointer over the toast: hold it on screen. The user is reading
    /// it or reaching for Undo — dismissing under the cursor loses the
    /// only chance to undo.
    func pauseDismiss() {
        dismissTask?.cancel()
        dismissTask = nil
    }

    /// Pointer left: give a short grace period, then dismiss.
    func resumeDismiss() {
        guard current != nil else { return }
        scheduleDismiss(after: 2.0)
    }

    func dismiss() {
        dismissTask?.cancel()
        withAnimation(DS.Animation.standard) {
            current = nil
        }
    }

    func showSuccess(_ text: String, icon: String = "checkmark.circle.fill", onUndo: (() -> Void)? = nil) {
        show(ToastMessage(icon: icon, text: text, style: .success, onUndo: onUndo))
    }

    func showInfo(_ text: String, icon: String = "info.circle.fill") {
        show(ToastMessage(icon: icon, text: text, style: .info))
    }
}

/// Toast overlay view, placed at bottom of popover.
struct ToastOverlay: View {
    let toastState: ToastState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.activeSkin) private var skin

    var body: some View {
        VStack {
            Spacer()
            if let toast = toastState.current {
                HStack(spacing: DS.Spacing.sm) {
                    Image(systemName: toast.icon)
                        .font(.footnote)
                        .foregroundStyle(toast.color(for: skin))
                        .contentTransition(.symbolEffect(.replace))
                    Text(toast.text)
                        .font(.footnote)
                        .foregroundStyle(skin.resolvedTextPrimary)
                        // Long messages wrap to a second line instead
                        // of pushing the capsule past the popover edges.
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    // HIG: Provide undo for destructive actions
                    if let onUndo = toast.onUndo {
                        Button {
                            Haptics.tap()
                            onUndo()
                            toastState.dismiss()
                        } label: {
                            Text("Undo")
                                .font(.footnote)
                                .fontWeight(skin.resolvedFontWeight)
                                .foregroundStyle(skin.accentColor)
                                // The bare footnote word was a ~30×13 pt
                                // target for the only recovery path —
                                // pad the hit area, not the look.
                                .padding(.horizontal, DS.Spacing.xs)
                                .padding(.vertical, DS.Spacing.xxs)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        // ⌘Z is where every Mac user's hand goes after a
                        // mistake. The chord lives on the visible button,
                        // so it exists only while an undoable toast is on
                        // screen and never shadows text-field undo at
                        // any other time.
                        .keyboardShortcut("z", modifiers: .command)
                        .help("Undo (\u{2318}Z)")
                        .accessibilityLabel("Undo")
                    }
                }
                // PRINCIPLES §2 — density: the toast carries icon +
                // footnote text and an optional Undo button. 16/12 inner
                // padding made the capsule sit taller than the popover
                // header; 12/8 keeps it legible at glanceable size
                // without crowding the rest of the surface beneath it.
                .padding(.horizontal, DS.Spacing.md)
                .padding(.vertical, DS.Spacing.sm)
                .background(skin.resolvedPlatterMaterial)
                .clipShape(Capsule())
                // Toast is a floating notification — z2 (modal/overlay plane)
                // so it reads as «above the body», not «inside it».
                .elevation(.z2, skin: skin)
                .onHover { hovering in
                    if hovering { toastState.pauseDismiss() } else { toastState.resumeDismiss() }
                }
                // Side margin so a two-line toast never touches the
                // popover edge (§12).
                .padding(.horizontal, DS.Spacing.md)
                .padding(.bottom, DS.Spacing.md)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.9)),
                            removal: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95))
                        )
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Status: \(toast.text)\(toast.onUndo != nil ? ". Undo available." : "")")
            }
        }
        .animation(
            reduceMotion ? DS.Animation.quick : DS.Animation.gentleBounce,
            value: toastState.current?.id
        )
    }
}
