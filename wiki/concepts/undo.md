# Undo

> **Kind:** concept
> **Sources:** Bubo/Presentation/Views/Components/Banner/ToastView.swift, Bubo/Application/Optimizer/OptimizerService.swift
> **Last ingest:** 2026-11-30 (rev: rewritten — `UndoService` was never wired to any call site and was deleted; undo runs through `ToastState`)
> **Related:** [`design-principles.md`](design-principles.md), [`../modules/views.md`](../modules/views.md), [`../modules/services.md`](../modules/services.md)

## What

Per PRINCIPLES §5 ("Undo over confirmation"), Bubo replaces "Are you sure?" dialogs with instant action plus an undo toast. There is no central undo registry: each call site passes its own inverse closure to the toast.

## Shape

| Symbol | Where | Role |
|---|---|---|
| `ToastMessage.onUndo: (() -> Void)?` | `Presentation/Views/Components/Banner/ToastView.swift:10` | When non-nil the toast renders an Undo button |
| `ToastState.showSuccess(_:icon:onUndo:)` | `ToastView.swift:88` | Entry point used by call sites |
| `ToastState.show(_:duration:)` | `ToastView.swift:45` | Duration defaults to `readingDuration(for:)` (2.5–8 s by text length); undo toasts stay at least 6 s; hovering the toast pauses dismissal (`pauseDismiss` / `resumeDismiss`) |
| `ToastState.dismiss()` | `ToastView.swift:81` | Hide without undoing |

`MenuBarScreenModel.toastState` is the instance the popover uses; `ToastOverlay` renders it.

## Optimizer undo

Applied schedules are reverted by `OptimizerService.undoLast(reminderService:)`, which replays `lastSnapshot` through `rollbackApplied(_:reminderService:)` (`Application/Optimizer/OptimizerService.swift`). Callers such as `MenuBarView.runQuickAction` pass it as the toast's `onUndo`.

## Limits

- Depth is one: a new toast replaces the previous one and drops its closure.
- The closure runs synchronously on the main actor.

## Cross-references

- PRINCIPLES §5: prefer undo over confirmation for reversible destructive actions.
- Confirm dialogs remain for branching destructive choices (PRINCIPLES §4).
