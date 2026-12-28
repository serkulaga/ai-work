#!/usr/bin/env python3
"""Runs the debug build of Dozebot in many situations at once, each with a pretend Mac and pretend Claude files,
and checks what the app would do. It never changes how this Mac sleeps. Run `swift build` first."""
import datetime, json, os, pathlib, subprocess, sys, tempfile, threading, time

APP = pathlib.Path(__file__).resolve().parent.parent / ".build/debug/Dozebot"
SLEEP, DISABLE, ENABLE = "pmset sleepnow", "sudo pmset -a disablesleep 1", "sudo pmset -a disablesleep 0"
CWD, SESSION = "/tmp/some.project", "11111111-2222-3333-4444-555555555555"


class Run:
    """One copy of the app. Settings default to: sleep right after the work ends."""

    def __init__(self, root, mac=None, settings=None, claude="busy", minutes=10, limit_in=None, usage=None, usage_age=0, dead=False, crashed=False):
        self.root = pathlib.Path(root)
        self.state = {"idleSeconds": 9999, "batteryPercent": 80, "permissions": ["lid", "wake"], **(mac or {})}
        self.worker = subprocess.Popen(["/bin/sleep", "120"])  # stands in for Claude's process
        if dead:
            self.worker.kill()
            self.worker.wait()
        self.set_mac()
        self.write("settings.json", {"sleepDelayMinutes": 0, **(settings or {})})
        if usage:
            self.write(".claude.json", {"cachedUsageUtilization": {"fetchedAtMs": (time.time() - usage_age) * 1000, "utilization": {
                "five_hour": {"utilization": usage, "resets_at": self.iso(3600)}, "seven_day": {"utilization": 10, "resets_at": self.iso(9e4)}}}})
        if crashed:
            self.write("crashed", True)
        entry = {"type": "assistant"}
        if limit_in:
            entry.update(isApiErrorMessage=True, error="rate_limit", quotaLimits={"resetsAt": int(time.time()) + limit_in})
        transcript = self.write(f".claude/projects/{CWD.replace('/', '-').replace('.', '-')}/{SESSION}.jsonl", entry)
        old = time.time() - minutes * 60
        os.utime(transcript, (old, old))
        if claude:
            self.set_claude(claude, minutes)
        self.app = subprocess.Popen([APP], env={"DOZEBOT_TEST": str(root), "HOME": str(root), "PATH": "/usr/bin:/bin"},
                                    stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)

    @staticmethod
    def iso(seconds):
        return (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=seconds)).isoformat()

    def write(self, name, value):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        new = path.with_suffix(".new")
        new.write_text(json.dumps(value) + "\n")
        return new.replace(path)

    def set_mac(self, **changes):
        self.state.update(changes)
        self.write("mac.json", self.state)

    def set_claude(self, status, minutes=0.0):
        self.write(f".claude/sessions/{self.worker.pid}.json", {
            "pid": self.worker.pid, "sessionId": SESSION, "cwd": CWD, "name": "Task", "status": status,
            "statusUpdatedAt": (time.time() - minutes * 60) * 1000, "entrypoint": "cli", "kind": "interactive", "version": "2.1.0"})

    @property
    def actions(self):
        log = self.root / "actions.log"
        return log.read_text().splitlines() if log.exists() else []

    def wait(self, seconds=2.0, until=None):
        """Lets the app run. Does what the recorded pmset commands would do to the Mac."""
        end = time.time() + seconds
        while time.time() < end and not (until and any(a.startswith(until) for a in self.actions)):
            changes = [a for a in self.actions if a in (DISABLE, ENABLE)]
            if changes and self.state.get("sleepDisabled", False) != (changes[-1] == DISABLE):
                self.set_mac(sleepDisabled=changes[-1] == DISABLE)
            time.sleep(0.05)
        assert self.app.poll() is None, f"the app ended: {self.app.stderr.read()[-300:]}"

    def expect(self, *wanted, never=(), seconds=12):
        for action in wanted:
            self.wait(seconds, until=action)
            assert any(a.startswith(action) for a in self.actions), f"no '{action}' in {self.actions}"
        self.never(*never)

    def never(self, *unwanted):
        for action in unwanted:
            assert not any(a.startswith(action) for a in self.actions), f"unexpected '{action}' in {self.actions}"

    def stop(self):
        for process in (self.app, self.worker):
            if process.poll() is None:
                process.terminate()
        self.app.wait(5)


def idle_mac_sleeps(run):
    r = run(claude="idle")
    r.expect(SLEEP, never=[DISABLE])

def no_claude_at_all_sleeps(run):
    run(claude=None).expect(SLEEP)

def crashed_claude_does_not_count(run):
    run(claude="busy", dead=True).expect(SLEEP, never=[DISABLE])

def working_on_charger_stays_awake_and_quit_restores_sleep(run):
    r = run()
    r.expect(DISABLE)
    r.wait()
    r.never(SLEEP, ENABLE)
    r.app.terminate()
    assert r.app.wait(5) == 0, "did not quit normally"
    assert r.actions[-1] == ENABLE, r.actions

def sleeps_when_work_ends(run):
    r = run()
    r.expect(DISABLE)
    r.wait()
    r.set_claude("idle")
    r.expect("notify Claude finished: Task, 10 min", ENABLE, SLEEP)
    assert r.actions.index(ENABLE) < r.actions.index(SLEEP), r.actions

def works_with_lid_closed_on_charger(run):
    r = run()
    r.expect(DISABLE)
    r.set_mac(lidClosed=True)
    r.wait()
    r.never(SLEEP, ENABLE)

def lid_closed_on_battery_sleeps_while_working(run):
    r = run(mac={"onBattery": True})
    r.wait()
    r.never(SLEEP, DISABLE)  # open lid: awake, and closing it must put the Mac to sleep

def unplugging_with_lid_closed_sleeps(run):
    r = run()
    r.expect(DISABLE)
    r.set_mac(lidClosed=True)
    r.wait(1)
    r.set_mac(onBattery=True)
    r.expect(ENABLE, SLEEP, seconds=20)

def battery_rule_can_be_changed(run):
    r = run(mac={"onBattery": True}, settings={"rules": {"chargerOpen": "whileWorking", "chargerClosed": "whileWorking", "batteryOpen": "whileWorking", "batteryClosed": "whileWorking"}})
    r.expect(DISABLE, never=[SLEEP])

def low_battery_sleeps_while_working(run):
    run(mac={"onBattery": True, "batteryPercent": 15}).expect(SLEEP, never=[DISABLE])

def without_permission_only_lid_open_rules(run):
    r = run(mac={"permissions": []})
    r.wait()
    r.never("sudo", SLEEP)

def always_awake_without_claude(run):
    r = run(claude="idle", settings={"rules": {"chargerOpen": "always", "chargerClosed": "normal", "batteryOpen": "normal", "batteryClosed": "normal"}})
    r.wait()
    r.never(SLEEP, DISABLE)

def video_keeps_the_mac_awake(run):
    r = run(claude="idle", mac={"otherApps": ["Safari"]})
    r.wait()
    r.never(SLEEP)

def someone_at_the_mac_keeps_it_awake(run):
    r = run(claude="idle", mac={"idleSeconds": 0}, settings={"sleepDelayMinutes": 5})
    r.wait()
    r.never(SLEEP, "notify")

def warns_before_sleep(run):
    run(claude="idle", settings={"sleepDelayMinutes": 1}).expect("notify Sleeping in 1 minute", never=[SLEEP])

def waiting_for_an_answer_notifies_and_sleeps(run):
    r = run()
    r.expect(DISABLE)
    r.set_claude("waiting")
    r.expect("notify Claude needs you", ENABLE, SLEEP)

def waiting_can_count_as_work(run):
    r = run(claude="waiting", settings={"waitingCountsAsWork": True})
    r.expect(DISABLE, never=[SLEEP])

def stuck_session_does_not_hold_the_mac(run):
    run(minutes=30).expect(SLEEP, never=[DISABLE])

def high_usage_notifies(run):
    run(usage=93).expect("notify Plan usage is at 93%")

def asks_for_new_usage_once_while_working(run):
    r = run(usage=20, usage_age=3600)
    r.expect("refresh usage")
    r.wait()
    assert r.actions.count("refresh usage") == 1, r.actions

def does_not_ask_for_usage_that_is_new(run):
    r = run(usage=20)
    r.expect(DISABLE)
    r.wait()
    r.never("refresh usage")

def does_not_ask_for_usage_while_idle(run):
    r = run(claude="idle", usage=20, usage_age=3600)
    r.expect(SLEEP)
    r.wait()
    r.never("refresh usage")

def does_not_ask_for_usage_with_the_warning_off(run):
    r = run(usage=20, usage_age=3600, settings={"usageWarning": 0})
    r.expect(DISABLE)
    r.wait()
    r.never("refresh usage")

def continues_after_the_limit(run):
    r = run(claude="idle", limit_in=4, settings={"afterLimit": "all", "sleepDelayMinutes": 5})
    r.expect(f"resume {SESSION} in {CWD}", "notify Claude is working again", DISABLE, never=[SLEEP])
    r.wait()
    assert sum(a.startswith("resume") for a in r.actions) == 1, r.actions

def does_not_continue_unchosen_tasks(run):
    r = run(claude="idle", limit_in=3, settings={"afterLimit": "chosen", "sleepDelayMinutes": 5})
    r.wait(7)
    r.never("resume")

def does_not_continue_what_you_continued(run):
    r = run(claude="idle", limit_in=4, settings={"afterLimit": "all", "sleepDelayMinutes": 5})
    r.wait(1.5)
    r.write(f".claude/projects/-tmp-some-project/{SESSION}.jsonl", {"type": "user"})
    r.wait(6)
    r.never("resume")

def does_not_continue_with_lid_closed_on_battery(run):
    r = run(claude="idle", mac={"onBattery": True, "lidClosed": True}, limit_in=3, settings={"afterLimit": "all", "sleepDelayMinutes": 5})
    r.wait(6)
    r.never("resume")
    r.set_mac(lidClosed=False)
    r.expect("resume")


def workflow_agents_count_as_progress(run):
    r = run(minutes=30, settings={"sleepDelayMinutes": 5})
    log = f".claude/projects/-tmp-some-project/{SESSION}/subagents/workflows/wf_1/agent.jsonl"
    r.write(log, {"type": "assistant"})
    # Only the file itself changes while an agent works, not the folders above it.
    old = time.time() - 1800
    for path in [r.root / log, *(r.root / log).parents][:4]:
        os.utime(path, (old, old))
    r.wait(1)
    before = len(r.actions)
    r.wait(1.5)
    assert len(r.actions) == before, r.actions  # stuck
    os.utime(r.root / log)
    r.expect(DISABLE)

def new_session_that_asks_at_once_notifies(run):
    r = run(claude=None, settings={"sleepDelayMinutes": 5})
    r.wait(2)
    r.set_claude("waiting")
    r.expect("notify Claude needs you")

def work_that_starts_again_removes_the_warning(run):
    r = run(claude="idle", settings={"sleepDelayMinutes": 1})
    r.expect("notify Sleeping in 1 minute")
    r.never("remove notification")
    r.set_claude("busy")
    r.expect("remove notification Sleeping in 1 minute", never=[SLEEP])

def leaves_sleep_off_if_you_turned_it_off(run):
    r = run(claude="idle", mac={"sleepDisabled": True})
    r.wait(3)
    r.app.terminate()
    r.app.wait(5)
    r.never(SLEEP, ENABLE, DISABLE)

def turns_sleep_back_on_after_a_crash(run):
    run(claude="idle", mac={"sleepDisabled": True}, crashed=True).expect(ENABLE, SLEEP)

def wakes_the_mac_for_a_paused_task(run):
    r = run(claude="idle", limit_in=3600, settings={"afterLimit": "all"})
    r.expect(SLEEP, "sudo pmset schedule wake")
    r.wait()
    r.never("sudo pmset schedule cancel")
    # Someone goes on with the task by hand.
    r.write(f".claude/projects/-tmp-some-project/{SESSION}.jsonl", {"type": "user"})
    r.expect("sudo pmset schedule cancel wake")
    times = [a.split(" wake ")[1] for a in r.actions if "schedule" in a]
    assert len(times) == 2 and times[0] == times[1], times

def quitting_cancels_the_wake_up(run):
    r = run(claude="idle", limit_in=3600, settings={"afterLimit": "all"})
    r.expect("sudo pmset schedule wake")
    r.app.terminate()
    r.app.wait(5)
    r.never("resume")
    assert any(a.startswith("sudo pmset schedule cancel wake") for a in r.actions), r.actions

def does_not_wake_for_unchosen_tasks(run):
    r = run(claude="idle", limit_in=3600)
    r.expect(SLEEP)
    r.wait()
    r.never("sudo pmset schedule")


TESTS = [value for value in list(globals().values()) if getattr(value, "__code__", None) and value.__code__.co_varnames[:1] == ("run",)]
failures = {}


def check(test):
    with tempfile.TemporaryDirectory() as root:
        runs = []
        try:
            test(lambda **options: runs.append(Run(root, **options)) or runs[-1])
        except Exception as error:
            failures[test.__name__] = f"{type(error).__name__}: {error}"
        finally:
            for r in runs:
                r.stop()


if __name__ == "__main__":
    # A few at a time, so that slow starts don't look like failures.
    slots = threading.Semaphore(8)

    def in_turn(test):
        with slots:
            check(test)

    threads = [threading.Thread(target=in_turn, args=(test,)) for test in TESTS]
    [t.start() for t in threads]
    [t.join() for t in threads]
    for test in TESTS:
        print("FAIL" if test.__name__ in failures else "ok  ", test.__name__.replace("_", " "), failures.get(test.__name__, ""))
    print(f"{len(TESTS)} situations, {len(failures)} failed")
    sys.exit(bool(failures))
