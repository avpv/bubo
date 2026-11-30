# Event pipeline

> **Kind:** architecture
> **Sources:** Bubo/Infrastructure/Apple/, Bubo/Application/Reminders/ReminderService.swift, Bubo/Infrastructure/Apple/EventKitSyncCoordinator.swift, Bubo/Infrastructure/Notifications/NotificationScheduler.swift, Bubo/Composition/AppDelegate/AppDelegate.swift
> **Last ingest:** 2026-11-30 (rev: added "Sync triggers" section — sync starts at launch, re-runs on popover open and wake, rebuilds the store on an access grant. Prior rev 2026-07-18: "Staleness watchdog" section)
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

`EventKitSyncCoordinator.syncNow()` (`Infrastructure/Apple/EventKitSyncCoordinator.swift:273`) does not rebuild the shared `EKEventStore` on the periodic path (single exception: the access-grant flip, see «Sync triggers» below). Rebuilding it on every sync tore down the IPC connection to `calendard` that delivers `EKEventStoreChanged`, so external edits (new/deleted events from iCloud, Google, Exchange) could stop reaching the app. `AppleCalendarService.rebuildStore()` (`Infrastructure/Apple/AppleCalendarService.swift:136`) still exists but is only called after a TCC authorization grant, when a fresh store is needed to pick up the new access — from Settings, or once from `syncNow()` via `CalendarEventSource.rebuildStore()`.

Instead of flushing a cache, `fetchAndUpdate()` (`EventKitSyncCoordinator.swift:246`) — the re-fetch driven by the post-sync cascade (`schedulePostSyncRefresh`, `:215`) — compares the freshly fetched `[CalendarEvent]` slice against `lastEmittedEvents` (`:78`) and only calls `onEventsUpdated` when something actually changed, so the 4/12/30/60s cascade doesn't churn the UI.

## What the fetch drops

`AppleCalendarService.fetchEvents` (`Infrastructure/Apple/AppleCalendarService.swift`) filters the `EKEvent` list before conversion: all-day events, events with `status == .canceled`, invitations where the current user's `participantStatus` is `.declined` (Calendar.app hides these by default, EventKit still returns them), and events for which `refresh()` returns false. Calendars unchecked in Calendar.app's sidebar are not filtered — EventKit does not expose that state; the user narrows the set in Settings → Calendars (`ReminderSettings.selectedCalendarIds`). When none of the saved ids match an existing calendar (identifiers change when an account is re-added), the fetch falls back to all calendars and logs `selected_calendars_missing`.

## Sync triggers

`EventKitSyncCoordinator.syncNow()` is reached from six places:

| Trigger | Where | Notes |
|---|---|---|
| App launch | `BuboApp.init` (`Composition/App/App.swift`) calls `ReminderService.startSync()` and `RemindersSyncService.startSync()` | Not tied to the popover: badge, reminders and full-screen alerts work before the first click. `start()` is idempotent (`hasStarted`). |
| Periodic timer | `startSyncTimer()` | Every `settings.syncIntervalMinutes`. |
| `EKEventStoreChanged` | observer in `init` → `scheduleAppleCalendarRefresh()` | Debounced 1 s. |
| Popover open | `MenuBarView.handleAppear` → `ReminderService.syncIfOlder(than: 10)` | Skipped when a sync landed in the last 10 s; always runs when never synced. |
| Wake from sleep | `NSWorkspace.didWakeNotification` → `handleWake()` | Re-arms the timer, syncs after 3 s. No-op before `start()`. |
| Watchdog | `watchdogTick(now:)` | See "Staleness watchdog". |

Access grant: `syncNow()` tracks `lastKnownAccess`. On a no-access → access flip it calls `CalendarEventSource.rebuildStore()` once before fetching, because a store created before the grant returns empty results. This covers grants made in System Settings, which bypass the Settings-tab Connect flow that already rebuilt the store.

## Staleness watchdog

A second, independent timer (`startWatchdog()` / `watchdogTick(now:)` in `EventKitSyncCoordinator.swift`) checks once a minute whether `lastSyncDate` is older than `max(3 × syncIntervalMinutes, 15 min)` (`EventKitSyncCoordinator.isStale(lastSync:now:intervalMinutes:)`, pure/static). Its job is to catch the sync loop itself dying — a `syncTimer` lost across sleep/wake or invalidated without restart — which no per-sync error path can report. On a stale detection it heals first (re-arms the sync timer, runs `syncNow()`); a successful refresh clears the flag in the same turn, so the observable `isStale` property only stays `true` when the retry could not refresh (e.g. access revoked mid-flight). `ReminderService.isStale` proxies it to the UI. Never-synced is not stale — that state is already covered by `syncError` and the permission banners.

Consumers: the popover status slot (`SyncStaleBannerRow` — clickable, retries via `ReminderService.syncNow()`), the menu-bar icon failure mark (`SyncHealthEvaluator.menuBarWarning`, see [`../concepts/menu-bar-popover.md`](../concepts/menu-bar-popover.md)), and a warning row in Settings → General → Status. Note the honest limitation: EventKit exposes no per-account sync errors to third-party apps, so an upstream account failing in Calendar.app (the Apple-Calendar-⚠️ case) is invisible to Bubo — the watchdog covers Bubo's own pipeline only.

## Recurrence

Recurring events are expanded by `RecurrenceExpander` (`Domain/Recurrence/RecurrenceExpander.swift`). Individual occurrences that the user "deleted" are kept as tombstones in `ExcludedOccurrenceStore` (`Infrastructure/Persistence/ExcludedOccurrenceStore.swift`) so a single skip doesn't kill the series.

## Alert path

Per-event alert timers are scheduled by `NotificationScheduler` (`Infrastructure/Notifications/NotificationScheduler.swift`) based on `ReminderSettings.reminderIntervals` and per-event overrides from `ReminderOverrideStore`. When a timer fires:

1. A local `UserNotifications` banner is posted (fallback).
2. If `ReminderSettings.showFullScreenAlert` is on, the scheduler posts `Notification.Name.showFullScreenAlert`. `AppDelegate` observes it and presents `FullScreenAlertView` on every active screen. See [`../concepts/full-screen-alerts.md`](../concepts/full-screen-alerts.md).
