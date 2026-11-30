# Full-screen meeting alerts (J4)

> **Kind:** concept
> **Sources:** Bubo/Composition/AppDelegate/AppDelegate.swift, Bubo/Composition/AppDelegate/AppDelegate+Alerts.swift, Bubo/Presentation/Views/FullScreenAlert/FullScreenAlertView.swift, Bubo/Infrastructure/Notifications/NotificationScheduler.swift, Sources/Domain/Reminders/ReminderSettings.swift
> **Last ingest:** 2026-11-30 (PR #614: digit-key snooze, started-event countdown, key hint; `NotificationScheduler.swift` post/decl refs re-based to `:399`/`:442`). Prior: 2026-05-14 (rev: line refs bumped to current source — `NotificationScheduler.swift` gate `:185`; `AppDelegate.swift` observer `:61`, `pendingAlerts` `:34`, `KeyableWindow` `:8–20`; `AppDelegate+Alerts.swift` enqueue `:18`, `showNextPendingAlert` `:43`)
> **Related:** [`../architecture/event-pipeline.md`](../architecture/event-pipeline.md), [`../modules/app.md`](../modules/app.md)

## What

The defining product feature: before a meeting, **the entire screen goes dark** with a countdown timer and meeting title. The user cannot accidentally swipe it away. Multiple reminder intervals (e.g. 30/10/1 min) can stack so the alerts grow more urgent.

## How it fires

1. `ReminderService` publishes `upcomingEvents`.
2. `NotificationScheduler` (`Infrastructure/Notifications/NotificationScheduler.swift`) reads each event's `reminderIntervals` (from `ReminderSettings` + per-event `ReminderOverrideStore`) and schedules `UserNotifications` triggers.
3. When a trigger fires and `ReminderSettings.showFullScreenAlert` is on (gate at `NotificationScheduler.swift:185`), the scheduler posts `Notification.Name.showFullScreenAlert` (`NotificationScheduler.swift:399`, declared at `:442`) with `userInfo` `["event": CalendarEvent, "minutesBefore": Int, "nextEvent": CalendarEvent?]`.
4. `AppDelegate` observes that name (`AppDelegate.swift:61`). The observer routes via `enqueueAlert(event:minutesBefore:nextEvent:)` (`AppDelegate+Alerts.swift:18`) which either shows the alert immediately or appends to `pendingAlerts`.
5. The alert window is a `KeyableWindow` (overrides `canBecomeKey`/`canBecomeMain` so keyboard shortcuts work — `AppDelegate.swift:8–20`) hosting `FullScreenAlertView` with countdown, title, and join/dismiss actions.
6. A small `UserNotifications` banner is also posted as a fallback in case the windowing path fails.

The pending-alert queue (`pendingAlerts` at `AppDelegate.swift:34`) is FIFO. On dismiss, `showNextPendingAlert()` (`AppDelegate+Alerts.swift:43`) pops and skips entries whose `startDate` has already passed — no point showing an alert that would auto-dismiss immediately.

## Dismissal

The alert dismisses on join, on snooze, or when the meeting begins. Snooze posts a `.snoozeReminder` notification; `ReminderService` observes it (`Application/Reminders/ReminderService.swift:230`) and re-arms the reminder with the chosen offset.

## Snooze options and keys

- `FullScreenAlertView.snoozeOptions(secondsRemaining:)` (`FullScreenAlertView.swift:351`, `nonisolated static`) picks the chips by time left: ≤3 min `[1, 2]`, ≤7 `[2, 5]`, ≤15 `[5, 10]`, ≤30 `[5, 10, 15]`, otherwise `[10, 20, 30]`; none once the event has started.
- Digit keys `1…n` snooze by the n-th chip. Handled in the alert's local key monitor (`AppDelegate+Alerts.swift:172–191`), without ⌘/⌃/⌥, resolving against the same static function so keys match the chips on screen. Each chip shows its digit.
- The hint line is built by `keyHint(snoozeCount:)`: «Return to join · Esc to dismiss» with a meeting link, «Return or Esc to dismiss» without, plus «1–n to snooze» when chips exist.
- After the start time the countdown shows elapsed time under the label «Running for» (previously «Started!»).
- With a meeting link, Dismiss renders as a quiet outlined button (`dismissIsQuiet`) and the Join button falls back to the label «Meeting» when `meetingServiceName` is nil.

## Wallpaper

The alert background is a `WallpaperDefinition` (`Presentation/Views/Skins/Wallpaper/WallpaperDefinition.swift`) chosen by the user in `AppearanceTabView`. Stock wallpaper images ship under `Bubo/Resources/`.

## Cross-references

- The pre-meeting flow is paired with the post-join flow (`JoinRibbonView`) — see [`join-ribbon.md`](join-ribbon.md).
- Per-event customizations (intervals, custom title) live in `ReminderOverrideStore` and `EventAttributeOverrideStore`.
