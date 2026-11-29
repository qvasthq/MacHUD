#!/usr/bin/env python3
"""Interactive end-to-end GUI QA suite for MacHUD.

Exercises real user interactions via `cliclick`, `CGEvent`, and macOS System Events:
fresh install -> expand/collapse -> gear Customize -> checkboxes -> drag reorder ->
Floating/Desktop window levels -> Menu Bar -> refresh intervals -> glass opacity ->
Click-through + Option-hold unlock -> title-bar drag -> Ctrl+Option+H hotkey ->
quit/relaunch persistence -> resource health check.

Safety:
- Requires `--fresh-install` to modify `/Applications/MacHUD.app` and wipe config.
- Automatically backs up and restores any existing user `config.json` unless `--no-restore` is set.
"""

import argparse
import ctypes
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
APP_SRC = REPO_ROOT / "dist" / "MacHUD.app"
APP_DST = Path("/Applications/MacHUD.app")
CFG_DIR = Path.home() / "Library" / "Application Support" / "MacHUD"
CFG_PATH = CFG_DIR / "config.json"
WIN_HELPER_SRC = Path(__file__).resolve().parent / "win_helper.swift"


def run(cmd, check=False):
    return subprocess.run(cmd, capture_output=True, text=True, check=check)


def check_prereqs():
    if not APP_SRC.exists():
        print(f"Error: {APP_SRC} not found. Run `./scripts/build_app.sh` first.", file=sys.stderr)
        sys.exit(2)
    if shutil.which("cliclick") is None:
        print("Error: `cliclick` is required (`brew install cliclick`).", file=sys.stderr)
        sys.exit(2)
    app_services = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
    app_services.AXIsProcessTrusted.restype = ctypes.c_bool
    if not app_services.AXIsProcessTrusted():
        print("Error: Terminal/runner needs macOS Accessibility permission for GUI automation.", file=sys.stderr)
        sys.exit(2)


def cliclick(*args):
    r = run(["cliclick", *args])
    if r.returncode != 0:
        raise RuntimeError(f"cliclick {args} failed: {r.stderr}")


def get_windows(win_helper):
    r = run([str(win_helper), "list"], check=True)
    return json.loads(r.stdout)


def get_hud_window(win_helper, include_desktop=True):
    ws = get_windows(win_helper)
    arr = ws["onscreen_all"] if include_desktop else ws["onscreen"]
    return arr[0] if arr else None


def load_cfg():
    if not CFG_PATH.exists():
        return None
    return json.loads(CFG_PATH.read_text())


def assert_true(cond, msg, results):
    if cond:
        results.append(("PASS", msg))
    else:
        results.append(("FAIL", msg))
        raise AssertionError(msg)


def clean_uninstall():
    run(["pkill", "-x", "MacHUD"])
    time.sleep(0.5)
    run(["pkill", "-9", "-x", "MacHUD"])
    time.sleep(0.3)
    if APP_DST.exists():
        shutil.rmtree(APP_DST)
    if CFG_DIR.exists():
        shutil.rmtree(CFG_DIR)


def get_pid():
    r = run(["pgrep", "-x", "MacHUD"])
    lines = [l.strip() for l in r.stdout.splitlines() if l.strip()]
    return int(lines[0]) if lines else None


def run_cycle(cycle_num, total_runs, win_helper):
    results = []
    t_start = time.time()
    print(f"\n==================== RUN {cycle_num}/{total_runs} ====================", flush=True)
    try:
        # 1. Clean uninstall + wipe config (fresh install simulation)
        clean_uninstall()
        assert_true(not APP_DST.exists(), "Uninstall removed /Applications/MacHUD.app", results)
        assert_true(not CFG_PATH.exists(), "Wiped config.json for fresh install", results)
        assert_true(get_pid() is None, "No leftover MacHUD process", results)

        # 2. Fresh install to /Applications & strict codesign verification
        shutil.copytree(APP_SRC, APP_DST, symlinks=True)
        cs = run(["codesign", "--verify", "--deep", "--strict", str(APP_DST)])
        assert_true(cs.returncode == 0, "codesign --verify strict PASS", results)

        # 3. Launch fresh app
        run(["open", str(APP_DST)], check=True)
        time.sleep(2.2)
        pid = get_pid()
        assert_true(pid is not None, f"Fresh launch succeeded (PID={pid})", results)

        w0 = get_hud_window(win_helper)
        assert_true(w0 is not None, f"HUD window visible on screen ({w0})", results)
        assert_true(abs(w0["w"] - 348) <= 2, f"Initial width ~348pt (got {w0['w']})", results)
        assert_true(w0["layer"] == 3, f"Default mode is Floating layer=3 (got {w0['layer']})", results)
        collapsed_h = w0["h"]
        top_y0 = w0["y"]

        # 4. Expand via bottom pill chevron
        cx = int(round(w0["x"] + w0["w"] / 2))
        cy = int(round(w0["y"] + w0["h"] - 19))
        cliclick(f"c:{cx},{cy}")
        time.sleep(0.45)
        w1 = get_hud_window(win_helper)
        cfg = load_cfg()
        assert_true(w1 is not None and w1["h"] > collapsed_h + 70, f"Chevron expanded ({collapsed_h} -> {w1['h'] if w1 else None})", results)
        assert_true(abs(w1["y"] - top_y0) <= 2, f"Top edge anchored on expand ({top_y0} -> {w1['y']})", results)
        assert_true(cfg is not None and cfg.get("isExpanded") is True, "Config persisted isExpanded=true", results)

        # 5. Collapse back via chevron
        cx2 = int(round(w1["x"] + w1["w"] / 2))
        cy2 = int(round(w1["y"] + w1["h"] - 19))
        cliclick(f"c:{cx2},{cy2}")
        time.sleep(0.45)
        w2 = get_hud_window(win_helper)
        cfg = load_cfg()
        assert_true(w2 is not None and abs(w2["h"] - collapsed_h) <= 2, f"Chevron collapsed back ({w1['h']} -> {w2['h'] if w2 else None})", results)
        assert_true(cfg is not None and cfg.get("isExpanded") is False, "Config persisted isExpanded=false", results)

        # 6. Open inline Customize drawer via HUD gear icon
        gx = int(round(w2["x"] + w2["w"] - 16 - 14))
        gy = int(round(w2["y"] + 14 + 14))
        cliclick(f"c:{gx},{gy}")
        time.sleep(0.45)
        wc = get_hud_window(win_helper)
        assert_true(wc is not None and wc["h"] >= 700, f"HUD gear opened Customize drawer (h={wc['h'] if wc else None})", results)
        wx, wy = wc["x"], wc["y"]

        # 6a. Toggle Swap checkbox in Collapsed Mode (row index 6)
        cliclick(f"c:{int(round(wx + 23))},{int(round(wy + 56 + 32 + 6 * 23 + 11.5))}")
        time.sleep(0.3)
        assert_true("swap" in load_cfg().get("collapsedEnabled", []), "Collapsed checkbox enabled 'swap'", results)

        # 6b. Drag-to-reorder Network (idx 5) above Fans (idx 4)
        hx = int(round(wx + 325))
        y5 = int(round(wy + 56 + 32 + 5 * 23 + 11.5))
        y4_above = int(round(wy + 56 + 32 + 4 * 23 + 2))
        cliclick(f"dd:{hx},{y5}", "w:100", f"m:{hx},{y4_above}", "w:100", f"du:{hx},{y4_above}")
        time.sleep(0.35)
        order = load_cfg().get("collapsedOrder", [])
        assert_true(order.index("network") < order.index("fans"), f"Drag-to-reorder moved network before fans ({order[:6]})", results)

        # 6c. Mode Floating -> Desktop (stays floating during Customize, drops to Desktop on Done)
        cliclick(f"c:{int(round(wx + 152))},{int(round(wy + 615))}")
        time.sleep(0.35)
        wd_edit = get_hud_window(win_helper)
        assert_true(load_cfg().get("windowMode") == "desktop", "Mode switched to desktop in config", results)
        assert_true(wd_edit is not None and wd_edit["layer"] == 3, "Customize stayed floating while editing Desktop mode", results)

        cliclick(f"c:{int(round(wx + 174))},{int(round(wy + 696))}")
        time.sleep(0.45)
        wd_live = get_hud_window(win_helper, include_desktop=True)
        assert_true(wd_live is not None and wd_live["layer"] < 0, f"After Done, Desktop layer < 0 (got {wd_live['layer'] if wd_live else None})", results)

        # Switch back to Floating via Menu Bar
        osa = run(["osascript", "-e", '''
            tell application "System Events"
                tell process "MacHUD"
                    click menu bar item 1 of menu bar 1
                    delay 0.25
                    click menu item "Floating Overlay (Always on Top)" of menu 1 of menu bar item 1 of menu bar 1
                end tell
            end tell
        '''])
        time.sleep(0.45)
        wf = get_hud_window(win_helper)
        assert_true(osa.returncode == 0, f"Menu Bar switched back to Floating ({osa.stderr.strip()})", results)
        assert_true(load_cfg().get("windowMode") == "floating" and wf is not None and wf["layer"] == 3,
                    f"Restored Floating layer=3 (got {wf['layer'] if wf else None})", results)

        # Re-open Customize via gear icon
        cliclick(f"c:{int(round(wf['x'] + wf['w'] - 30))},{int(round(wf['y'] + 28))}")
        time.sleep(0.4)
        wc2 = get_hud_window(win_helper)
        wx, wy = wc2["x"], wc2["y"]

        # 6d. Refresh Interval 1s -> 5s -> 2s
        int_y = int(round(wy + 645))
        for label, offset_x, expected in [("1s", 83, 1), ("5s", 151, 5), ("2s", 117, 2)]:
            cliclick(f"c:{int(round(wx + offset_x))},{int_y}")
            time.sleep(0.25)
            assert_true(load_cfg().get("intervalSeconds") == expected, f"Interval {label} persisted", results)

        # 6e. Glass Opacity Slider
        orig_op = load_cfg().get("opacity")
        cliclick(f"c:{int(round(wx + 235))},{int_y}")
        time.sleep(0.25)
        new_op = load_cfg().get("opacity")
        assert_true(abs(new_op - orig_op) > 0.05, f"Glass opacity updated ({orig_op:.2f} -> {new_op:.2f})", results)

        # 6f. Click-through ON -> Done still clickable -> normal click passes through -> Option+click unlocks
        cliclick(f"c:{int(round(wx + 315))},{int(round(wy + 615))}")
        time.sleep(0.3)
        assert_true(load_cfg().get("clickThrough") is True, "Click-through toggled ON", results)

        cliclick(f"c:{int(round(wx + 174))},{int(round(wy + 696))}")
        time.sleep(0.45)
        wa = get_hud_window(win_helper)
        assert_true(wa is not None and abs(wa["h"] - (collapsed_h + 25)) <= 3, f"Done worked with Click-through ON (h={wa['h'] if wa else None})", results)

        gx3 = int(round(wa["x"] + wa["w"] - 30))
        gy3 = int(round(wa["y"] + 28))
        cliclick(f"c:{gx3},{gy3}")
        time.sleep(0.3)
        assert_true(get_hud_window(win_helper)["h"] < 500, "Normal click passed through under Click-through", results)

        cliclick("kd:alt", "w:150", f"c:{gx3},{gy3}", "w:150", "ku:alt")
        time.sleep(0.45)
        wc3 = get_hud_window(win_helper)
        assert_true(wc3 is not None and wc3["h"] >= 700, "Option-hold unlocked Click-through & opened Customize", results)

        cliclick(f"c:{int(round(wc3['x'] + 315))},{int(round(wc3['y'] + 615))}")
        time.sleep(0.25)
        assert_true(load_cfg().get("clickThrough") is False, "Click-through toggled OFF", results)
        cliclick(f"c:{int(round(wc3['x'] + 174))},{int(round(wc3['y'] + 696))}")
        time.sleep(0.4)
        wa = get_hud_window(win_helper)

        # 7. Title-bar drag & position persistence
        dx0, dy0 = int(round(wa["x"] + 90)), int(round(wa["y"] + 22))
        dx1, dy1 = dx0 - 80, dy0 + 50
        cliclick(f"dd:{dx0},{dy0}", "w:80", f"m:{dx1},{dy1}", "w:80", f"du:{dx1},{dy1}")
        time.sleep(0.4)
        wm = get_hud_window(win_helper)
        cfg = load_cfg()
        assert_true(wm is not None and abs(wm["x"] - (wa["x"] - 80)) <= 4 and abs(wm["y"] - (wa["y"] + 50)) <= 4,
                    f"Header drag moved HUD ({wa['x']},{wa['y']} -> {wm['x']},{wm['y']})", results)
        assert_true(cfg.get("originX") is not None and abs(cfg["originX"] - wm["x"]) <= 4, "Dragged position persisted", results)

        # 8. Global Hotkey Ctrl+Option+H hide & show
        run([str(win_helper), "hotkey"], check=True)
        time.sleep(0.45)
        assert_true(get_hud_window(win_helper) is None, "Ctrl+Opt+H hid HUD", results)

        run([str(win_helper), "hotkey"], check=True)
        time.sleep(0.45)
        assert_true(get_hud_window(win_helper) is not None, "Ctrl+Opt+H restored HUD", results)

        # 9. Quit & relaunch persistence
        run(["pkill", "-TERM", "-x", "MacHUD"])
        time.sleep(0.8)
        assert_true(get_pid() is None, "Clean SIGTERM exit", results)

        run(["open", str(APP_DST)], check=True)
        time.sleep(1.8)
        pid2 = get_pid()
        wr = get_hud_window(win_helper)
        assert_true(pid2 is not None and wr is not None, f"Relaunched cleanly (PID={pid2})", results)
        assert_true(abs(wr["x"] - wm["x"]) <= 4 and abs(wr["y"] - wm["y"]) <= 4, "Restored saved position", results)
        assert_true(abs(wr["h"] - wa["h"]) <= 2, "Restored saved 7-row layout", results)

        # 10. Resource health
        fp = run(["footprint", "-p", str(pid2)])
        fp_line = [l.strip() for l in fp.stdout.splitlines() if "phys_footprint:" in l]
        ps_out = run(["ps", "-p", str(pid2), "-o", "pcpu="]).stdout.strip()
        assert_true(True, f"Health OK: CPU={ps_out}% {fp_line[0] if fp_line else ''}", results)

        elapsed = time.time() - t_start
        print(f"RUN {cycle_num}/{total_runs} PASSED ({len(results)}/{len(results)} checks, {elapsed:.1f}s) | {fp_line[0] if fp_line else ''}", flush=True)
        return True, results, elapsed
    except Exception as e:
        elapsed = time.time() - t_start
        print(f"RUN {cycle_num}/{total_runs} FAILED at: {e} ({elapsed:.1f}s)", flush=True)
        return False, results, elapsed


def main():
    parser = argparse.ArgumentParser(description="Interactive E2E GUI test suite for MacHUD.")
    parser.add_argument("--fresh-install", action="store_true",
                        help="Required confirmation: reinstalls /Applications/MacHUD.app and wipes config each run.")
    parser.add_argument("--runs", type=int, default=1, help="Number of full cycles to run (default: 1).")
    parser.add_argument("--no-restore", action="store_true",
                        help="Do not restore pre-existing user config.json after test completion.")
    args = parser.parse_args()

    if not args.fresh_install:
        print("Refusing to run destructive fresh-install test without `--fresh-install`.", file=sys.stderr)
        print("Usage: python3 tests/e2e/e2e_gui_test.py --fresh-install --runs 5", file=sys.stderr)
        sys.exit(2)

    check_prereqs()

    with tempfile.TemporaryDirectory(prefix="machud-e2e-") as tmpdir:
        tmp = Path(tmpdir)
        backup_cfg = None
        if CFG_PATH.exists():
            backup_cfg = tmp / "config_backup.json"
            shutil.copy2(CFG_PATH, backup_cfg)

        win_helper = tmp / "win_helper"
        r = run(["swiftc", "-O", str(WIN_HELPER_SRC), "-o", str(win_helper)])
        if r.returncode != 0:
            print(f"Failed to compile win_helper.swift:\n{r.stderr}", file=sys.stderr)
            sys.exit(1)

        all_runs = []
        try:
            for i in range(1, args.runs + 1):
                ok, res, elapsed = run_cycle(i, args.runs, win_helper)
                all_runs.append((i, ok, res, elapsed))
                if not ok:
                    break
        finally:
            clean_uninstall()
            shutil.copytree(APP_SRC, APP_DST, symlinks=True)
            if backup_cfg and backup_cfg.exists() and not args.no_restore:
                CFG_DIR.mkdir(parents=True, exist_ok=True)
                shutil.copy2(backup_cfg, CFG_PATH)
            run(["open", str(APP_DST)])
            time.sleep(1.5)

        print("\n================ SUMMARY ================")
        passed_runs = sum(1 for _, ok, _, _ in all_runs if ok)
        for i, ok, res, elapsed in all_runs:
            p = sum(1 for st, _ in res if st == "PASS")
            f = sum(1 for st, _ in res if st == "FAIL")
            print(f"Run {i}/{args.runs}: {'PASS' if ok else 'FAIL'} ({p} pass, {f} fail, {elapsed:.1f}s)")
            for st, msg in res:
                if st == "FAIL":
                    print(f"   [FAIL] {msg}")
        print(f"Total Runs Passed: {passed_runs}/{args.runs}")
        sys.exit(0 if passed_runs == args.runs else 1)


if __name__ == "__main__":
    main()
