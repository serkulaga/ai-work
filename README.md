# AI Work

A macOS menu bar app that keeps the Mac awake while Claude Code works, and lets it sleep when the work ends.

<img src="docs/panel.png" width="340" alt="The panel: Staying awake, two sessions working, plan usage">

- **Four sleep rules**, one for each combination of charger or battery and lid open or closed.
- **Sees Claude's work.** It lists every Claude Code session as working, needs you, idle, no progress or
  paused. A click opens the session.
- **Notifies you** when Claude finishes, needs an answer, looks stuck or is close to a plan limit.
- **Continues after a plan limit.** It can wake the Mac when the limit resets and go on with the tasks you choose.

## Install

```sh
make install
```

Needs macOS 13 or later, Xcode or the Command Line Tools, and Claude Code. The app opens in the menu bar:

| Icon | Meaning |
|---|---|
| Outline robot, eyes closed | The Mac can sleep |
| Outline robot, eyes open | Stays awake, but sleeps if you close the lid |
| Solid robot | Stays awake with the lid closed too |
| Robot with a dot | A session needs you or looks stuck |

## Sleep rules

| Default | Lid open | Lid closed |
|---|---|---|
| On charger | Awake while Claude works | Awake while Claude works |
| On battery | Awake while Claude works | Normal sleep |

Each rule can also be **Normal sleep** or **Always awake**, in Settings > Sleep. **Stay awake** and
**Normal sleep** in the panel override all four until you go back to **Auto**.

When the work ends, the Mac sleeps after 5 minutes, but only if nobody is using it and no other app, such
as a video or a call, keeps it awake. On battery below 20% it can sleep even while Claude works.

With the lid closed the Mac gets hot. Don't put it in a bag while Claude works.

## Permissions

| Permission | What it is for | What it allows |
|---|---|---|
| Lid closed | The two lid-closed rules | `pmset -a disablesleep 0` and `1` |
| Wake | Waking the Mac after a plan limit resets | `pmset schedule wake` |

macOS asks for your admin password once for each. The app saves them as `/etc/sudoers.d/ai-work-lid` and
`ai-work-wake`, and Settings can remove them. Everything else works without them.

`disablesleep` is a system setting that outlives the app. AI Work turns it off when it quits. If the app
crashes, open it again, or run `sudo pmset -a disablesleep 0`.

## Good to know

- A session counts as stuck after 20 minutes without progress. A long build can look like that, so there is
  a **Keep waiting** button, and the time can be changed.
- A continued task runs in the background (`claude agents` lists it). If its window is still open, Claude
  Code continues in a copy. It still stops for approvals, and the folder must already be trusted.
- Plan usage is what Claude Code saved last. Claude Code rarely updates it, so AI Work runs `claude -p "/usage"`
  when you open the panel and the numbers are 5 minutes old. While Claude works it does that every 10 minutes,
  unless the usage warning is off. It uses no tokens. The panel shows the time of the numbers.
- The app only reads Claude's files: the status files in `~/.claude/sessions`, the end of stopped sessions
  and the usage in `~/.claude.json`. It sends nothing itself, but the `/usage` command makes Claude Code ask
  Anthropic. These files are not a documented interface, so a Claude Code update can break the detection.

## Development

```sh
make test   # unit tests, then the real app in 27 situations with a pretend Mac and pretend Claude files
make run    # build and open it from build/
.build/debug/AIWork --pictures /tmp/pictures   # pictures of every window with sample data
```

`Sources/AIWorkCore` holds the decisions and has no system calls. `Sources/AIWork` reads the Mac and Claude's
files, acts, and shows the windows. The design is in
[docs/superpowers/specs](docs/superpowers/specs/2026-12-26-ai-work-design.md).
