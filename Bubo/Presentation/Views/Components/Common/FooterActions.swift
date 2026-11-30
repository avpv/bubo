import SwiftUI
import AppKit

/// Footer of the popover. Three controls share one row: a primary
/// «New Event» split-menu (⌘N opens the detailed New Event form;
/// «New Task…» and the one-line task Quick Add (⇧⌘N) live as menu
/// escapes), a borderless «Tasks» link (⌘T) and an ellipsis «More»
/// menu (settings, quit), plus a Sync button (⌘R).
///
/// ⌘N and ⇧⌘N are registered here only while this view is mounted —
/// i.e. on the `.list` route. Every other route re-registers them via
/// hidden twins in `MenuBarView.keyboardShortcutsLayer`, so the chords
/// work from any popover screen without ever having two claimants.
///
/// PRINCIPLES §1: one primary action, dominant. The trailing edge
/// speaks one borderless voice — `Tasks` and `More` use the same
/// subdued `subheadline` style so they don't fight each other or the
/// loud `New Event` button.
struct FooterActions: View {
    @Binding var navigation: MenuBarNavigation
    let reminderService: ReminderService
    let toastState: ToastState
    /// Presentation flag for the task Quick Add popover anchored on
    /// the primary button. Owned by the screen model so the ⇧⌘N path
    /// and the button's menu item share one source of truth.
    @Binding var quickAddPresented: Bool
    /// Commit a Quick Add task (title, explicit minutes or nil).
    let onQuickAddTask: (String, Int?) -> Void
    /// Settings-derived skin (`settings.selectedSkin`), used by
    /// `.skinBarBackground` and the ellipsis menu's `.tint`.
    /// Identical to the `@Environment(.activeSkin)` value the host
    /// publishes; passed explicitly because `.skinBarBackground` is
    /// part of the bar styling, not the content.
    let activeSkin: SkinDefinition
    /// Optional working-hours window — needed by the "Copy
    /// availability" menu item (S2 fix) so the listed free slots
    /// honour the user's actual workday. nil = the menu item is
    /// hidden; preview surfaces and call sites that don't wire the
    /// optimizer keep their previous footer behaviour.
    var workingHours: ClosedRange<Int>? = nil
    /// Optional explicit working-days set (`Calendar.weekday`
    /// integers, 1 = Sunday). Filters Saturday / Sunday out of the
    /// copy-availability list when the user's workdays are
    /// Mon–Fri. nil = no day filter applied.
    var workingDays: Set<Int>? = nil

    @Environment(\.activeSkin) private var skin

    var body: some View {
        HStack {
            // Primary CTA — `.flexible` size = minWidth 100, lg internal
            // horizontal padding. AddEventView's primary uses the same
            // treatment so both screens' primary actions carry equal
            // weight.
            Menu {
                Button {
                    Haptics.tap()
                    navigation = .newTask(prefillTitle: "", prefillDuration: nil)
                } label: {
                    Label("New Task\u{2026}", systemImage: "plus.circle")
                }
                Button {
                    Haptics.tap()
                    quickAddPresented = true
                } label: {
                    Label("Quick Add\u{2026}", systemImage: "bolt")
                }
                // Registered on the menu item so the menu *displays*
                // ⇧⌘N next to «Quick Add…» (macOS convention — a
                // tooltip-only shortcut is invisible exactly where
                // people look for it). Off `.list` the hidden twin in
                // `keyboardShortcutsLayer` takes over.
                .keyboardShortcut("n", modifiers: [.command, .shift])
            } label: {
                // Honest label: the primary action creates an event —
                // the detailed New Event form, restored by user decision
                // 2026-07-16 (UX_AUDIT.md F8 amendments). Tasks live one
                // step away in the menu: the «New Task…» form and the
                // one-line Quick Add (⇧⌘N).
                Label("New Event", systemImage: "plus")
            } primaryAction: {
                Haptics.tap()
                navigation = .addEvent()
            }
            .buttonStyle(.action(role: .primary))
            .help("New event (\u{2318}N) \u{00B7} tasks in the menu (Quick Add: \u{21E7}\u{2318}N)")
            .keyboardShortcut("n", modifiers: .command)
            .popover(isPresented: $quickAddPresented, arrowEdge: .top) {
                QuickAddView(
                    onAdd: onQuickAddTask,
                    onDetails: { title, minutes in
                        // ⇧↩ — the popover closes first so the push to
                        // the form isn't hidden behind it.
                        quickAddPresented = false
                        navigation = .newTask(
                            prefillTitle: title, prefillDuration: minutes
                        )
                    },
                    onDismiss: { quickAddPresented = false }
                )
            }

            Spacer()

            // Tasks — secondary, borderless. Routes to the backlog screen
            // where task creation lives in its own composer. PRINCIPLES §1:
            // shares the trailing edge with `More` under a single style.
            Button {
                Haptics.tap()
                navigation = .backlog
            } label: {
                Text("Tasks")
            }
            .buttonStyle(.borderless)
            // PRINCIPLES §8: type sizes come from macOS text styles, not
            // hand-tuned points. `subheadline` reads one step below the
            // primary `Add` and pairs with the same subdued role for
            // `More` next to it (§1: one borderless voice on the
            // trailing edge).
            .font(DS.Typography.row(skin: skin, weight: .regular))
            .foregroundStyle(skin.resolvedTextSecondary)
            .keyboardShortcut("t", modifiers: .command)
            .help("Tasks (\u{2318}T)")

            // Sync — a button of its own, not a menu item: when the
            // timeline looks out of date this is the one thing the user
            // reaches for, and it must not be a hunt. Pulls the latest
            // from the calendar accounts themselves.
            Button {
                Haptics.tap()
                reminderService.syncFromServers()
                toastState.showInfo("Syncing calendars\u{2026}", icon: "arrow.triangle.2.circlepath")
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderless)
            .font(DS.Typography.row(skin: skin, weight: .regular))
            .foregroundStyle(skin.resolvedTextSecondary)
            .keyboardShortcut("r", modifiers: .command)
            .help("Sync calendars (\u{2318}R)")
            .accessibilityLabel("Sync calendars")

            Menu {

                // S2 — "Don't show the chaos". One quick action that
                // emits the next 3 free slots in copy-ready plain text
                // so the user can paste them into Slack / Mail / iMessage
                // without revealing their actual calendar. Hidden when
                // the host hasn't wired `workingHours` (preview surfaces).
                if let hours = workingHours {
                    Button {
                        Haptics.tap()
                        let copied = AvailabilityComposer.copyToPasteboard(
                            events: reminderService.allEvents,
                            workingHours: hours,
                            workingDays: workingDays,
                            limit: 3
                        )
                        if copied > 0 {
                            toastState.showSuccess(
                                copied == 1
                                    ? "Copied 1\u{00A0}free slot"
                                    : "Copied \(copied)\u{00A0}free slots",
                                icon: "doc.on.clipboard.fill"
                            )
                        } else {
                            toastState.showInfo(
                                "No free slots in the next week",
                                icon: "doc.on.clipboard"
                            )
                        }
                    } label: {
                        // No ellipsis — the copy happens immediately, no
                        // further input is gathered (HIG menus: ellipsis
                        // only «when the action requires more information»).
                        Label("Copy Availability", systemImage: "doc.on.clipboard")
                    }
                    .help("Copy the next 3 free slots to the clipboard")
                }

                OpenSettingsButton()
                    .keyboardShortcut(",", modifiers: .command)
                Divider()
                // Plain, not `.destructive` — quitting destroys no data
                // (HIG buttons: destructive role is for data-destroying
                // actions; the system Quit item is never red).
                Button("Quit Bubo") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("More")
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            // PRINCIPLES §8: replace hand-tuned 14pt with the macOS
            // `subheadline` style so the trailing edge speaks one
            // consistent voice with the `Tasks` button next to it.
            .font(DS.Typography.row(skin: skin, weight: .regular))
            .foregroundStyle(skin.resolvedTextSecondary)
            .symbolRenderingMode(.monochrome)
            .tint(activeSkin.resolvedToolbarTint)
            .help("More")
        }
        .padding(.horizontal, DS.Spacing.contentMargin)
        .frame(height: DS.Size.actionFooterHeight)
        .skinBarBackground(activeSkin)
        // Top hairline separates the footer bar from the list above.
        // One hairline idiom product-wide (PRINCIPLES §11): the same
        // SkinSeparator that closes the header bar, so skins theme
        // both structural lines together — the previous hand-mixed
        // `fg-1` rectangle drifted from the skin's separator style.
        .overlay(alignment: .top) {
            SkinSeparator()
                .allowsHitTesting(false)
        }
    }
}
