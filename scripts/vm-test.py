#!/usr/bin/env python3
"""Drives Hindola inside the test VM with real apps and real input, and
checks the same rules as the simulator against real window frames.

  scripts/vm-test.py [--vm hindola-vm] [--random N] [--seed S] [--out DIR]

Writes results.json (every step: action, frames, violations, timings) and
summary.md, plus a screenshot for each violation, under build/vm-share/results.
"""
import argparse, json, random, subprocess, time, os, sys, datetime

ap = argparse.ArgumentParser()
ap.add_argument("--vm", default="hindola-vm")
ap.add_argument("--random", type=int, default=40, help="random steps after the scripted ones")
ap.add_argument("--seed", type=int, default=1)
ap.add_argument("--label", default="")
args = ap.parse_args()

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S") + (f"-{args.label}" if args.label else "")
OUT_HOST = os.path.join(ROOT, "build", "vm-share", "results", stamp)
OUT_VM = f"/Volumes/My Shared Files/share/results/{stamp}"
os.makedirs(OUT_HOST, exist_ok=True)

def vm(cmd, timeout=60):
    r = subprocess.run(["tart", "exec", args.vm, "/bin/sh", "-c", cmd], capture_output=True, text=True, timeout=timeout)
    return r.stdout.strip()

def drive(*a):
    return vm("hindola-driver " + " ".join(str(x) for x in a))

def frames():
    return json.loads(drive("frames"))

KEYS = {"H": 4, "L": 37, "J": 38, "K": 40, "R": 15, "F": 3, "C": 8, "=": 24, "G": 5, "[": 33, "]": 30,
        "T": 17, "O": 31, "/": 44, "P": 35, "N": 45, "ESC": 53, "W": 13, "M": 46, "Q": 12, "Z": 6}

def key(k, mods=""):
    drive("key", KEYS[k], mods or "-")

# Real apps in the base image. Another window: bring the app forward and
# press Cmd-N, as a person would (no AppleScript, so no Automation prompts).
APPS = ["TextEdit", "Safari", "Finder", "Notes", "Calendar", "Terminal"]
SINGLE = {"Notes", "Calendar"}

def new_window(app):
    vm(f"open -a {app}")
    time.sleep(0.8)
    if app not in SINGLE:
        drive("key", 45, "m")

def visible(w, s):
    x0, x1 = max(w["x"], s["x"]), min(w["x"] + w["w"], s["x"] + s["w"])
    return max(0, x1 - x0)

def check(f, step):
    v = []
    s = f["screens"][0]
    # Only ordinary document windows: dialogs, panels and sheets aren't tiled.
    shown = [w for w in f["windows"] if visible(w, s) > 12 and w["owner"] != "Hindola" and w.get("subrole") == "AXStandardWindow"]
    for i, a in enumerate(shown):
        for b in shown[i + 1:]:
            ox = min(a["x"] + a["w"], b["x"] + b["w"]) - max(a["x"], b["x"])
            oy = min(a["y"] + a["h"], b["y"] + b["h"]) - max(a["y"], b["y"])
            # Overlap only counts on screen.
            ox = min(ox, visible({"x": max(a["x"], b["x"]), "w": ox}, s)) if ox > 0 else ox
            if ox > 2 and oy > 2:
                v.append({"kind": "overlap", "detail": f'{a["owner"]} and {b["owner"]} overlap by {int(ox)}x{int(oy)}'})
    front = [w for w in f["windows"] if w["pid"] == f["frontPid"] and w.get("subrole") == "AXStandardWindow"]
    if front:
        w = front[0]  # CGWindowList is front to back
        if w["w"] <= s["w"] + 1 and (w["x"] < s["x"] - 1 or w["x"] + w["w"] > s["x"] + s["w"] + 1):
            v.append({"kind": "focus-offscreen", "detail": f'{w["owner"]} at x {int(w["x"])}-{int(w["x"] + w["w"])}'})
    for x in v:
        x["step"] = step
    return v

def frame_map(f):
    return {w["id"]: (round(w["x"]), round(w["y"]), round(w["w"]), round(w["h"]), w["owner"]) for w in f["windows"]
            if w["owner"] != "Hindola" and w.get("subrole") == "AXStandardWindow"}

results, violations = [], []

def record(step, action, f, t0):
    # A floated window is meant to sit over the tiled ones.
    v = [] if action == "float" else check(f, step)
    shot = None
    if v:
        shot = f"step{step:03d}.png"
        drive("shot", f"'{OUT_VM}/{shot}'")
    results.append({"step": step, "action": action, "seconds": round(time.time() - t0, 2), "front": f["front"],
                    "windows": f["windows"], "violations": v, "screenshot": shot})
    violations.extend(v)
    print(f"{step:3d} {action:40s} {'OK' if not v else '; '.join(x['kind'] + ': ' + x['detail'] for x in v)}", flush=True)

def settle():
    time.sleep(1.2)

def quit_hindola():
    vm("open -g 'hindola://quit'")
    time.sleep(2)

def start_hindola():
    vm("open /Applications/Hindola.app")
    time.sleep(4)
    # The crash guard runs the same executable with --guard: count the app only.
    n = vm("pgrep -fx /Applications/Hindola.app/Contents/MacOS/Hindola | wc -l").strip()
    if n != "1":
        sys.exit(f"expected one Hindola running, found {n}")

def restore_check(step, label, before):
    after = frame_map(frames())
    bad = []
    s = frames()["screens"][0]
    for wid, fr in before.items():
        # A window that started almost entirely off screen is brought back on
        # screen on purpose; only its size must match then.
        mostly_off = min(fr[0] + fr[2], s["x"] + s["w"]) - max(fr[0], s["x"]) < 100
        if wid in after and mostly_off:
            if after[wid][2:4] != fr[2:4]:
                bad.append(f"{fr[4]} size {after[wid][2:4]}, was {fr[2:4]}")
            continue
        if wid in after and after[wid][:4] != fr[:4]:
            bad.append(f"{fr[4]} at {after[wid][:4]}, was {fr[:4]}")
    for b in bad:
        violations.append({"kind": "not-restored", "detail": b, "step": step})
    results.append({"step": step, "action": label, "violations": [{"kind": "not-restored", "detail": b} for b in bad]})
    print(f"{step:3d} {label:40s} {'OK' if not bad else 'NOT RESTORED: ' + '; '.join(bad)}", flush=True)

# ---- Setup: a known desktop before Hindola starts, with exactly one Hindola
quit_hindola()
vm("pkill -x Hindola; true")
time.sleep(1)
# Close everything so each run starts from the same windows. Apps reopen
# the windows they had when quit (Terminal ignores the saved-state cleanup
# below), so close each window first.
for app in APPS:
    vm(f"open -a {app}; sleep 1.5; for i in $(seq 1 40); do hindola-driver key 13 m; sleep 0.1; done", timeout=120)
    vm(f"pkill -x {app}; true")
time.sleep(2)
# Apps reopen their last windows on launch; start every run from the same few.
vm("defaults write -g NSQuitAlwaysKeepsWindows -bool false; rm -rf ~/Library/Saved\\ Application\\ State/*; true")
vm("rm -f ~/Library/Application\\ Support/Hindola/session.json ~/Library/Application\\ Support/Hindola/originals.json")
vm("defaults write com.apple.TextEdit NSShowAppCentricOpenPanelInsteadOfUntitledFile -bool false")
for app in APPS:
    new_window(app)
time.sleep(3)
before = frame_map(frames())
step = 0

# ---- Scripted checks
start_hindola()
t0 = time.time(); record(step, "start", frames(), t0); step += 1
script = [
    ("focus right", lambda: key("L", "co")), ("focus right", lambda: key("L", "co")),
    ("focus right x4 (loop)", lambda: [key("L", "co") for _ in range(4)]),
    ("focus left", lambda: key("H", "co")),
    ("move right", lambda: key("L", "cos")), ("move left", lambda: key("H", "cos")),
    ("next width", lambda: key("R", "co")), ("full width", lambda: key("F", "co")), ("full width back", lambda: key("F", "co")),
    ("centre", lambda: key("C", "co")), ("tidy", lambda: key("=", "co")),
    ("stack left", lambda: key("[", "co")), ("pop out", lambda: key("]", "cos")),
    ("link right", lambda: key("G", "co")), ("move linked right", lambda: key("L", "cos")), ("unlink", lambda: key("G", "co")),
    ("tabbed", lambda: key("T", "co")), ("stacked", lambda: key("T", "co")),
    ("float", lambda: key("T", "cos")), ("tile again", lambda: key("T", "cos")),
    ("zoom", lambda: key("Z", "co")), ("zoom follows focus", lambda: key("L", "co")), ("zoom off", lambda: key("Z", "co")),
    ("overview open", lambda: key("O", "co")), ("overview close", lambda: key("ESC")),
    ("wheel with ctrl-opt", lambda: drive("wheel", 500, 400, -6, "co")),
]
for label, act in script:
    t0 = time.time(); act(); settle(); f = frames(); record(step, label, f, t0); step += 1
    # In zoom the front window fills the screen and nothing else shows.
    if label.startswith("zoom") and label != "zoom off":
        s = f["screens"][0]
        # macOS keeps a sliver of each parked window at the bottom edge; those don't count.
        shown = [w for w in f["windows"] if visible(w, s) > 12 and w["y"] < s["y"] + s["h"] - 80
                 and w["owner"] != "Hindola" and w.get("subrole") == "AXStandardWindow"]
        front = next((w for w in shown if w["pid"] == f["frontPid"]), None)
        # Terminal sizes in whole columns, so it can come out a little narrower.
        if len(shown) != 1 or not front or front["w"] < s["w"] - 60:
            violations.append({"kind": "zoom", "step": step - 1, "detail": f"{len(shown)} windows shown, front {front and front['w']} wide of {s['w']}"})

def front_titlebar(f):
    w = next((w for w in f["windows"] if w["pid"] == f["frontPid"]), None)
    return (w["x"] + w["w"] / 2, w["y"] + 12) if w else (400, 60)

for label, dx, flick in [("swipe left slow", -400, 0), ("swipe right slow", 400, 0), ("flick left", -900, 1), ("flick right", 900, 1)]:
    t0 = time.time(); x, y = front_titlebar(frames()); drive("swipe", int(x), int(y), dx, flick); settle()
    record(step, label, frames(), t0); step += 1

# Drag the front window by its title bar past its neighbour, then drop it on one.
for label, dx in [("drag to reorder", 450), ("drag onto neighbour (stack)", 260)]:
    t0 = time.time(); f = frames(); w = next(w for w in f["windows"] if w["pid"] == f["frontPid"])
    drive("drag", int(w["x"] + w["w"] / 2), int(w["y"] + 12), int(w["x"] + w["w"] / 2 + dx), int(w["y"] + 12)); time.sleep(1.5)
    record(step, label, frames(), t0); step += 1

t0 = time.time(); f = frames(); w = next(w for w in f["windows"] if w["pid"] == f["frontPid"])
drive("resize-edge", int(w["x"] + w["w"] - 2), int(w["y"] + w["h"] / 2), 120); time.sleep(1.5)
record(step, "resize right edge +120", frames(), t0); step += 1

for label, act in [("new TextEdit window", lambda: new_window("TextEdit")), ("close it", lambda: key("W", "m")),
                   ("minimise front", lambda: key("M", "m")),
                   ("hide front app", lambda: key("H", "m")), ("bring Finder back", lambda: vm("open -a Finder")),
                   ("full screen", lambda: drive("key", 3, "cm")), ("leave full screen", lambda: drive("key", 3, "cm"))]:
    t0 = time.time(); act(); time.sleep(2.5 if "full" in label else 1.2); record(step, label, frames(), t0); step += 1

# Pause must put everything back; resume must arrange again.
key("P", "cos"); time.sleep(1.5); restore_check(step, "pause restores", before); step += 1
key("P", "cos"); settle(); before = frame_map(frames()) if False else before
t0 = time.time(); record(step, "resume", frames(), t0); step += 1

# ---- Random steps
rng = random.Random(args.seed)
moves = [("L", "co"), ("H", "co"), ("L", "cos"), ("H", "cos"), ("R", "co"), ("F", "co"), ("=", "co"), ("[", "co"),
         ("]", "co"), ("]", "cos"), ("G", "co"), ("T", "co"), ("C", "co"), ("K", "co"), ("J", "co")]
for _ in range(args.random):
    t0 = time.time()
    r = rng.random()
    if r < 0.5:
        k, m = rng.choice(moves); key(k, m); label = f"key {m}-{k}"
    elif r < 0.7:
        x, y = front_titlebar(frames()); dx = rng.choice([-900, -400, 400, 900]); fl = rng.choice([0, 1])
        drive("swipe", int(x), int(y), dx, fl); label = f"swipe {dx} flick {fl}"
    elif r < 0.8:
        app = rng.choice(APPS); new_window(app); label = f"new {app} window"
    elif r < 0.88:
        key("W", "m"); label = "close front window"
    else:
        app = rng.choice(APPS); vm(f"open -a {app}"); label = f"activate {app}"
    settle(); record(step, label, frames(), t0); step += 1

# ---- A crash must put everything back too: the guard relaunches Hindola to
# restore windows from the crash record.
current = frame_map(frames())
vm("pkill -9 -fx /Applications/Hindola.app/Contents/MacOS/Hindola; true")
time.sleep(6)
restore_check(step, "crash (kill -9) restores", {k: v for k, v in before.items() if k in current}); step += 1
left = vm("pgrep -f Hindola.app/Contents/MacOS/Hindola | wc -l").strip()
if left != "0":
    violations.append({"kind": "guard", "detail": f"{left} Hindola processes left after crash restore", "step": step})
start_hindola(); settle()

# ---- Quit must put everything back
current = frame_map(frames())
quit_hindola()
restore_check(step, "quit restores (windows open before start)", {k: v for k, v in before.items() if k in current})

# ---- Report
log = vm("tail -50 ~/Library/Logs/Hindola/swipe.log 2>/dev/null | grep -E 'slow|disabled' | tail -10")
with open(os.path.join(OUT_HOST, "results.json"), "w") as fh:
    json.dump({"steps": results, "violations": violations, "swipeLogIssues": log}, fh, indent=1)
kinds = {}
for v in violations:
    kinds[v["kind"]] = kinds.get(v["kind"], 0) + 1
times = [r.get("seconds", 0) for r in results if "seconds" in r]
md = [f"# Hindola VM run {stamp}", "", f"{step + 1} steps, {len(violations)} violations.", ""]
md += [f"- {k}: {n}" for k, n in sorted(kinds.items(), key=lambda kv: -kv[1])] or ["- none"]
md += ["", f"Swipe log (slow events, listener disabled): {log or 'nothing'}", "", "## Violations", ""]
md += [f"- step {v['step']} {v['kind']}: {v['detail']}" for v in violations] or ["none"]
open(os.path.join(OUT_HOST, "summary.md"), "w").write("\n".join(md) + "\n")
print("\n".join(md[:8]))
print("results:", OUT_HOST)
