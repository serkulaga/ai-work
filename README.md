# Dozebot

A macOS menu bar app that keeps the Mac awake while Claude Code works, and lets it sleep when the work ends.

<img src="docs/panel.png" width="340" alt="The panel: Staying awake, two sessions working, plan usage">

- **Four sleep rules**, one for each combination of charger or battery and lid open or closed.
- **Sees Claude's work.** It lists every Claude Code session as working, needs you, idle, no progress or
  paused. A click opens the session.
- **Notifies you** when Claude finishes, needs an answer, looks stuck or is close to a plan limit.
- **Continues after a plan limit.** It can wake the Mac when the limit resets and go on with the tasks you choose.

## Install

Needs macOS 13 or later and Claude Code.

1. Download [Dozebot.pkg](https://github.com/serkulaga/dozebot/releases/latest/download/Dozebot.pkg) and open it.
2. macOS blocks it, because it isn't notarized by Apple. Click **Done**, then **Open Anyway** in
   System Settings > Privacy & Security.
3. Follow the installer. It asks for your admin password, puts Dozebot in Applications and opens it.

A download from Terminal isn't blocked:

```sh
curl -fL https://github.com/serkulaga/dozebot/releases/latest/download/Dozebot.pkg -o /tmp/Dozebot.pkg && open /tmp/Dozebot.pkg
```

To update, install the new version the same way. To remove Dozebot, remove its permissions in Settings, quit it and
delete it from Applications.

Before version 0.3.0 the app was called AI Work. Dozebot replaces it and keeps its settings and permissions.

To build it yourself, run `make install` in a copy of this repository. That needs Xcode or the Command Line Tools.

The app opens in the menu bar:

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
| Wake | Waking the Mac after a plan limit resets | `pmset schedule wake` and `pmset schedule cancel wake` |

macOS asks for your admin password once for each. The app saves them as `/etc/sudoers.d/ai-work-lid` and
`ai-work-wake`, and Settings can remove them. Everything else works without them.

If you allowed Wake before version 0.2.3, remove it and allow it again. The old one can't cancel a wake-up.

`disablesleep` is a system setting that outlives the app. Dozebot turns it off when it quits. If the app
crashes, open it again, or run `sudo pmset -a disablesleep 0`. If you turned `disablesleep` on yourself, the
app leaves it on and the panel says that sleep is turned off in macOS.

## Good to know

- A session counts as stuck after 20 minutes without progress. A long build can look like that, so there is
  a **Keep waiting** button, and the time can be changed.
- A continued task runs in the background (`claude agents` lists it). If its window is still open, Claude
  Code continues in a copy. It still stops for approvals, and the folder must already be trusted.
- Plan usage is what Claude Code saved last. Claude Code rarely updates it, so Dozebot runs `claude -p "/usage"`
  when you open the panel and the numbers are 5 minutes old. While Claude works it does that every 10 minutes,
  unless the usage warning is off. It uses no tokens. The panel shows the time of the numbers.
- Refreshing plan usage and continuing tasks need the `claude` command, not only the VS Code extension or the
  Claude app.
- Claude Code can keep the Mac awake by itself with `caffeinate`. Dozebot ignores that, so your rules decide.
- The app only reads Claude's files: the status files in `~/.claude/sessions`, the end of stopped sessions
  and the usage in `~/.claude.json`. It sends nothing itself, but the `/usage` command makes Claude Code ask
  Anthropic. These files are not a documented interface, so a Claude Code update can break the detection.

## Development

```sh
make test   # unit tests, then the real app in 35 situations with a pretend Mac and pretend Claude files
make run    # build and open it from build/
make icon   # draw the app icon again, after a change to the robot
.build/debug/Dozebot --pictures /tmp/pictures   # pictures of every window with sample data
```

`Sources/DozebotCore` holds the decisions and has no system calls. `Sources/Dozebot` reads the Mac and Claude's
files, acts, and shows the windows. The design is in
[docs/superpowers/specs](docs/superpowers/specs/2026-12-26-dozebot-design.md).

GitHub runs the tests on every push. A version tag also builds the installer and publishes it as a release:

```sh
git tag v0.3.0 && git push origin v0.3.0
```

## License

[MIT](LICENSE). Dozebot is an independent project and isn't made or endorsed by Anthropic.
