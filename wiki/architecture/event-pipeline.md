# Event pipeline

> **Kind:** architecture
> **Sources:** Bubo/Infrastructure/Apple/, Bubo/Application/Reminders/ReminderService.swift, Bubo/Infrastructure/Apple/EventKitSyncCoordinator.swift, Bubo/Infrastructure/Notifications/NotificationScheduler.swift, Bubo/Composition/AppDelegate/AppDelegate.swift
> **Last ingest:** 2026-11-30 (PR #614: fresh-store reads, push-connection self-heal, Sync button / `CalendarAppRefresher`, external-change notifications; line refs in «Sync robustness» re-based. Prior rev same day: added "Sync triggers" section — sync starts at launch, re-runs on popover open and wake, rebuilds the store on an access grant. Prior rev 2026-07-18: "Staleness watchdog" section)
> **Related:** [`overview.md`](overview.md), [`../concepts/full-screen-alerts.md`](../concepts/full-screen-alerts.md), [`../concepts/notifications-bus.md`](../concepts/notifications-bus.md)

## End-to-end path

```
EventKit (EKEvent)
  → AppleCalendarService (Infrastructure/Apple/AppleCalendarService.swift)
      conforms to CalendarEventSource protocol
      (`Infrastructure/Apple/CalendarEventSource.swift:19`)
  → EventKitSyncCoordinator (Infrastructure/Apple/EventKitSyncCoordinator.swift)
      polls + listens for EKEventStoreChanged
      applies ExcludedOccurrenceStore tombstones
      applies EventAttributeOverrideStore overlays
  → ReminderService.upcomingEvents : [CalendarEvent]    (@Observable)
  → consumed by:
      ├─ MenuBarView (timeline render)
      ├─ NotificationScheduler (per-event alert timers)
      ├─ OptimizerService (input to GA)
      └─ AppDelegate (sets up full-screen alert windows when timers fire)
```

## Why a wrapper type

`CalendarEvent` (in `Domain/Calendar/CalendarEvent.swift`) is Bubo's own value type — not `EKEvent`. The wrapper exists because:

- the app stores per-event overlays (color tag, reminder overrides, Pomodoro phase markers) that EventKit can't represent;
- the optimizer needs a `Sendable`, deterministic representation it can hash and shuffle;
- locally-created events live in SwiftData (`PersistedLocalEvent`) and must coexist with EventKit-sourced events behind a single type.

Conversion lives in `Optimizer/Models/EventConversion.swift` for the GA boundary.

## Local edits vs EventKit events

EventKit events are read-mostly. Bubo offers limited writes (create/edit) when the user picks a writable calendar; otherwise edits are stored as **overlays** in `EventAttributeOverrideStore` (color, custom name) or as **locally-authored** events in `LocalEventStore`. The merge happens in `EventKitSyncCoordinator`.

## Sync robustness: long-lived store

`EventKitSyncCoordinator.syncNow()` (`Infrastructure/Apple/EventKitSyncCoordinator.swift:349`) does not rebuild the shared `EKEventStore` on the periodic path (exceptions: the access-grant flip, see «Sync triggers» below, and the self-heal described next). Rebuilding it on every sync tore down the IPC connection to `calendard` that delivers `EKEventStoreChanged`, so external edits (new/deleted events from iCloud, Google, Exchange) could stop reaching the app. `AppleCalendarService.rebuildStore()` (`Infrastructure/Apple/AppleCalendarService.swift:190`) is called after a TCC authorization grant, when a fresh store is needed to pick up the new access — from Settings, or once from `syncNow()` via `CalendarEventSource.rebuildStore()` — and through `rebuildForSelfHeal(reason:)` (`:202`), the single entry point for coordinator-initiated rebuilds.

The shared store carries change pushes and writes only. Since PR #614:

- **Reads use a throwaway store.** `fetchEvents` (`AppleCalendarService.swift:208`) and `listCalendars` read through `freshReadStore()` (`:81`), a new `EKEventStore` per call, so a shared store whose `calendard` connection died (typically across sleep) cannot serve a frozen snapshot.
- **Remote-refresh requests use their own store.** `triggerRemoteRefresh()` (`:169`) sends `refreshSourcesIfNecessary()` over a separate `refreshStore`, replaced once older than 120 s (`refreshStoreLifetime`).
- **Push-connection self-heal.** `AppleCalendarService.lastPushActivityAt` (`:48`) records the later of store (re)creation and the last `EKEventStoreChanged`. `selfHealPushConnectionIfDead(eventsChanged:now:)` (`EventKitSyncCoordinator.swift:277`) runs in `syncNow()` and `fetchAndUpdate()`: when a fetch finds a changed event set while pushes have been silent for more than `pushSilenceThreshold` (10 min, `:268`), it calls `rebuildForSelfHeal(reason: "push_connection_dead")` and `triggerRemoteRefresh()`, at most once per `selfHealCooldown` (30 min, `:271`). The first emission never triggers it (no baseline).

Instead of flushing a cache, `fetchAndUpdate()` (`EventKitSyncCoordinator.swift:470`) — the re-fetch driven by the post-sync cascade (`schedulePostSyncRefresh`, `:439`) — compares the freshly fetched `[CalendarEvent]` slice against `lastEmittedEvents` (`:107`) and only calls `onEventsUpdated` when something actually changed, so the 4/12/30/60s cascade doesn't churn the UI.

## What the fetch drops

`AppleCalendarService.fetchEvents` (`Infrastructure/Apple/AppleCalendarService.swift`) filters the `EKEvent` list before conversion: all-day events, events with `status == .canceled`, invitations where the current user's `participantStatus` is `.declined` (Calendar.app hides these by default, EventKit still returns them), and events for which `refresh()` returns false. Calendars unchecked in Calendar.app's sidebar are not filtered — EventKit does not expose that state; the user narrows the set in Settings → Calendars (`ReminderSettings.selectedCalendarIds`). When none of the saved ids match an existing calendar (identifiers change when an account is re-added), the fetch falls back to all calendars and logs `selected_calendars_missing`.

## Sync triggers

`EventKitSyncCoordinator.syncNow()` is reached from seven places:

| Trigger | Where | Notes |
|---|---|---|
| App launch | `BuboApp.init` (`Composition/App/App.swift`) calls `ReminderService.startSync()` and `RemindersSyncService.startSync()` | Not tied to the popover: badge, reminders and full-screen alerts work before the first click. `start()` is idempotent (`hasStarted`). |
| Periodic timer | `startSyncTimer()` | Every `settings.syncIntervalMinutes`. |
| `EKEventStoreChanged` | observer in `init` → `scheduleAppleCalendarRefresh()` | Debounced 1 s. |
| Popover open | `MenuBarView.handleAppear` → `ReminderService.syncIfOlder(than: 10)` | Skipped when a sync landed in the last 10 s; always runs when never synced. |
| Wake from sleep | `NSWorkspace.didWakeNotification` → `handleWake()` (`EventKitSyncCoordinator.swift:323`) | Rebuilds the shared store up front (`rebuildForSelfHeal(reason: "wake_from_sleep")`, only when sync is enabled and access is granted), re-arms the timer, syncs after 3 s. No-op before `start()`. |
| Sync button | `ReminderService.syncFromServers()` (`Application/Reminders/ReminderService.swift:302`) | User-initiated only. Calls `CalendarAppRefresher.shared.reloadFromServers()`, then `syncNow()`. See "Sync button". |
| Watchdog | `watchdogTick(now:)` | See "Staleness watchdog". |

Access grant: `syncNow()` tracks `lastKnownAccess`. On a no-access → access flip it calls `CalendarEventSource.rebuildStore()` once before fetching, because a store created before the grant returns empty results. This covers grants made in System Settings, which bypass the Settings-tab Connect flow that already rebuilt the store.

## Sync button

`CalendarAppRefresher` (`Infrastructure/Apple/CalendarAppRefresher.swift:22`) makes Calendar.app itself fetch from the calendar servers, because `refreshSourcesIfNecessary()` is a request macOS may skip. `reloadFromServers()` (`:38`) runs `osascript -e 'tell application id "com.apple.iCal" to reload calendars'` out of process. If Calendar is not running it is launched hidden and non-activating, then terminated after `settleSeconds` (45 s) if still hidden and inactive. One request at a time (`inFlight`). New data arrives through the usual `EKEventStoreChanged` push.

- Requires Automation consent: `NSAppleEventsUsageDescription` (`Bubo/Info.plist`) and `com.apple.security.automation.apple-events` (`Bubo/Bubo.entitlements`, `Bubo/Bubo.adhoc.entitlements`). If declined, the script fails silently and the EventKit sync still runs.
- Call sites of `syncFromServers()`: footer Sync button (`Presentation/Views/Components/Common/FooterActions.swift:131`), `SyncStaleBannerRow` retry (`Presentation/Views/MenuBar/MenuBarView+MainContent.swift:153`), Settings → General «Sync Now» (`Presentation/Views/Settings/GeneralTabView.swift:600`).

## External change notifications

`ExternalCalendarChangeDetector.changes(previous:current:now:windowEnd:)` (`Infrastructure/Apple/ExternalCalendarChangeDetector.swift:42`) is a pure diff of two consecutive fetches, returning `[ExternalCalendarChange]` (`.removed(event)` / `.moved(event, newStart:)`, `:12`).

| Rule | Detail |
|---|---|
| Scope | Only calendar-owned events (`apple_` id prefix) that have not started and fall inside the fetch window. |
| Move vs removal | Occurrence ids embed the start time; a vanished id paired with a newly appeared id sharing `baseIdentifier(of:)` is `.moved`, otherwise `.removed`. |
| Wipeout guard | If `wipeoutGuardCount` (3) or more upcoming calendar events existed and the new fetch has none, nothing is reported (treated as an account/permission glitch). |

`EventKitSyncCoordinator.reportExternalChanges` (`EventKitSyncCoordinator.swift:294`) runs the diff against `lastEmittedEvents` on every live emission (`syncNow()`, `fetchAndUpdate()`) and, in `loadCachedEvents()` (`:569`), against the disk cache when the live fetch landed first — which reports changes made while Bubo was closed. It skips the diff when `selectedCalendarIds` changed since the previous emission and reports each occurrence id once (`reportedExternalChangeIds`, `:116`). Results go to `onExternalChanges` (`:54`), which `ReminderService` wires to `NotificationScheduler.notifyExternalChanges(_:)` (`ReminderService.swift:206`, `Infrastructure/Notifications/NotificationScheduler.swift:308`). That posts one notification per change, or a single summary above `calendarChangeBurstLimit` (3), gated by `ReminderSettings.notifyOnCalendarChanges` (default `true`, `Sources/Domain/Reminders/ReminderSettings.swift:105`; toggle in `Presentation/Views/Settings/RemindersTabView.swift:88`).

## Staleness watchdog

A second, independent timer (`startWatchdog()` / `watchdogTick(now:)` in `EventKitSyncCoordinator.swift`) checks once a minute whether `lastSyncDate` is older than `max(3 × syncIntervalMinutes, 15 min)` (`EventKitSyncCoordinator.isStale(lastSync:now:intervalMinutes:)`, pure/static). Its job is to catch the sync loop itself dying — a `syncTimer` lost across sleep/wake or invalidated without restart — which no per-sync error path can report. On a stale detection it heals first (re-arms the sync timer, runs `syncNow()`); a successful refresh clears the flag in the same turn, so the observable `isStale` property only stays `true` when the retry could not refresh (e.g. access revoked mid-flight). `ReminderService.isStale` proxies it to the UI. Never-synced is not stale — that state is already covered by `syncError` and the permission banners.

Consumers: the popover status slot (`SyncStaleBannerRow` — clickable, retries via `ReminderService.syncFromServers()`), the menu-bar icon failure mark (`SyncHealthEvaluator.menuBarWarning`, see [`../concepts/menu-bar-popover.md`](../concepts/menu-bar-popover.md)), and a warning row in Settings → General → Status. Note the honest limitation: EventKit exposes no per-account sync errors to third-party apps, so an upstream account failing in Calendar.app (the Apple-Calendar-⚠️ case) is invisible to Bubo — the watchdog covers Bubo's own pipeline only.

## Recurrence

Recurring events are expanded by `RecurrenceExpander` (`Domain/Recurrence/RecurrenceExpander.swift`). Individual occurrences that the user "deleted" are kept as tombstones in `ExcludedOccurrenceStore` (`Infrastructure/Persistence/ExcludedOccurrenceStore.swift`) so a single skip doesn't kill the series.

## Alert path

Per-event alert timers are scheduled by `NotificationScheduler` (`Infrastructure/Notifications/NotificationScheduler.swift`) based on `ReminderSettings.reminderIntervals` and per-event overrides from `ReminderOverrideStore`. When a timer fires:

1. A local `UserNotifications` banner is posted (fallback). Its title names the kind of item — «Focus block», «Task», «Meeting» (only when the event has a meeting link) or «Event» — followed by «in N min», «starting now» or «reminder» for a snooze (`sendSystemNotification`, `NotificationScheduler.swift:350`).
2. If `ReminderSettings.showFullScreenAlert` is on, the scheduler posts `Notification.Name.showFullScreenAlert`. `AppDelegate` observes it and presents `FullScreenAlertView` on every active screen. See [`../concepts/full-screen-alerts.md`](../concepts/full-screen-alerts.md).
