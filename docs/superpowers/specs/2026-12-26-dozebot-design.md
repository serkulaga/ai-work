# Dozebot: design

2026-12-26

## Goal

Claude Code can work alone for a long time. The Mac should stay awake exactly as long as that work needs it,
under rules that the user sets for charger or battery and lid open or closed. The app also shows what Claude
is doing and says when it needs the user.

## Decisions

| Question | Decision | Why |
|---|---|---|
| What is active work? | A session with the status `busy` in `~/.claude/sessions/<pid>.json` whose process runs | Claude Code updates it itself. Watching CPU or network guesses wrong. |
| Waiting for an answer? | Not work by default, can be changed | Otherwise one open question keeps the Mac awake all night. |
| No progress for 20 minutes? | Stuck, no longer work | A hung session must not empty the battery. |
| Battery with the lid closed? | Normal sleep by default, even during a task | The Mac may be in a bag. |
| Battery below 20%? | Sleep is allowed | Nothing is lost: Claude goes on after the Mac wakes. |
| How does it stay awake with the lid open? | An idle-sleep assertion, like `caffeinate -i` | No permission needed, and it ends with the app. |
| How with the lid closed? | `pmset -a disablesleep 1`, set before the lid closes | macOS has no other way without an external display. |
| Admin rights? | One sudoers file for each permission, with exact commands | One password instead of one for each change. No helper to install. |
| How does it sleep? | `pmset sleepnow` | Idle sleep may be off in macOS, so letting go isn't enough. |
| After a plan limit? | `claude --bg --resume <id>` one minute after the reset, only for chosen tasks by default | It costs usage, so the user decides. |
| Where does plan usage come from? | `~/.claude.json`, refreshed with `claude -p "/usage"` when the panel opens or while Claude works | Claude Code can leave the saved numbers unchanged for hours. Asking Anthropic directly would need the user's login token. |

## Parts

- `DozebotCore`: pure logic. `SleepPolicy` turns rules and state into what to hold. `SleepEngine` decides when
  to warn and sleep. `ClaudeSession`, `LimitPause` and `PlanUsage` parse Claude's files. `EventDetector` finds
  what is worth a notification. `PanelText` writes the panel.
- `Dozebot`: `PowerMonitor` and `ClaudeReader` read, `SleepControl`, `TaskResumer` and `UsageRefresher` act, `AppModel` connects
  them every 5 seconds, the rest is windows.

## When something fails

- Claude crashed: its file stays, but the process id and start time no longer match, so it doesn't count.
- The lid permission is missing or refused: the lid-closed rules act as Normal sleep, and the panel says so.
- `disablesleep` stayed on after a crash: the app saved that it turned it on, so the next start corrects it.
- `disablesleep` was turned on by someone else: the app doesn't touch it, doesn't put the Mac to sleep and offers a
  button to turn sleep back on. **Sleep now** turns it off too.
- A chosen task is unticked, continued by hand, or the app quits: the scheduled wake-up is cancelled.
- A task couldn't continue: a notification with Claude Code's own message. There is no second try.
- The usage refresh failed: the panel keeps the old numbers with their time. The next try is 5 or 10 minutes later.
- The session went on without the app before the reset: nothing is continued.

## Tests

- Unit tests for everything in `DozebotCore`.
- `scripts/test-app.py` runs the debug app against a pretend Mac and checks the commands it would run.
- By hand: closing the lid, the password dialog, notifications and waking up at a set time.
