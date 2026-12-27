<div align="center">

<img src="docs/app_icon.png" width="108" alt="MacHUD native macOS floating HUD icon" />

# MacHUD

*by [Qvast](https://github.com/qvasthq)*

**A system monitor shouldn't drain the system it monitors.**

Native **1.1 MB** floating HUD overlay and system monitor for **Apple Silicon Macs** (designed for **M1–M6+**, **macOS 13+**). Monitor live **CPU (E/P/S clusters)**, **GPU utilization (`IOReport`)**, **unified memory & swap**, **die temperatures**, **thermal state**, **fan RPM**, **system & compute power (watts)**, and **network throughput** — at **~0.2% CPU**, **22 MB RAM**, zero dependencies, **no `sudo`**, and **no Screen Recording permission**.

![macOS 13+ Apple Silicon M1 to M6+](https://img.shields.io/badge/macOS-13%2B_Apple_Silicon-111827?style=flat-square&logo=apple&logoColor=white)
![1.1 MB native app bundle](https://img.shields.io/badge/bundle-1.1_MB-0f766e?style=flat-square)
![0.2 percent steady 1-core CPU](https://img.shields.io/badge/CPU-~0.2%25-15803d?style=flat-square)
![Zero external dependencies](https://img.shields.io/badge/dependencies-0-374151?style=flat-square)
[![MIT License](https://img.shields.io/badge/license-MIT-2563eb?style=flat-square)](LICENSE)

</div>

---

https://github.com/user-attachments/assets/1afed938-260c-44b2-bd46-0bfecfeac161

<p align="center">
  <img src="docs/hero_showcase.png" width="800" alt="MacHUD Collapsed, Expanded, and Inline Customize frosted glass HUD views showing live Apple Silicon CPU, GPU, Memory, Temperatures, Fans, Network, Swap, Power, Thermal State, and CPU Clusters" />
</p>

## Why MacHUD?

Looking for a lightweight **MSI Afterburner** or **MangoHud**-style floating system HUD on macOS without root helpers or privacy prompts? MacHUD tracks live Apple Silicon system telemetry — CPU, GPU, memory, temperatures, fans, power, and network — over **fullscreen Metal games**, **local LLM inference (Ollama, MLX, llama.cpp)**, and **long builds**:

- **Floating or Desktop-Pinned with Opt-in Click-Through** — Keep MacHUD visible over native **fullscreen apps & Metal games** (including **macOS Game Mode**) as a non-activating `Floating` overlay, or pinned to the wallpaper (`Desktop` mode). Enable **Click-through** so clicks pass straight through the HUD into games, terminals, or IDEs, and hold **`⌥ Option`** anytime to drag or click controls.
- **Accurate Metal Gaming & Ray Tracing GPU Utilization** — MacHUD reads hardware GPU active residency directly from runtime-loaded `libIOReport.dylib` (`GPU Performance States` / `GPUPH`), avoiding the shared reset-on-read `0%` dropouts and Ray Tracing undercounting seen with `IOAccelerator`'s `PerformanceStatistics["Device Utilization %"]` (verified in *Control Ultimate Edition* and synthetic Metal Ray Tracing on Apple M6), with automatic fallback to `IOAccelerator` if `GPUPH` is unavailable.
- **No `sudo`, No Screen Recording** — Every sensor runs strictly in user space with zero privileged daemons. MacHUD omits per-app FPS capture by design so macOS never asks for Screen Recording permission or shows the orange menu-bar capture dot (pair MacHUD with Apple's built-in **Metal Performance HUD** when you also want per-app Metal FPS).
- **Near-Zero Observer Overhead** — Built in bare-metal C (`CTelemetry`) + native AppKit/`CALayer` (no Electron, no SwiftUI update loop). Runs on a single coalesced `.utility` efficiency-core timer (`250 ms` leeway) and drops to **0% CPU** when hidden, occluded, locked, or asleep.

## Monitored Metrics & Native APIs

All 10 metrics are toggleable and drag-reorderable independently for Collapsed and Expanded views, and unshown sensor groups are skipped at poll time:

| Metric | Native macOS Source (No `sudo`) | Details |
|---|---|---|
| **CPU & CPU Clusters** | Mach `host_processor_info` + `IODeviceTree:/cpus` | Total CPU % + sparkline; auto-detects 2-tier (`E/P`) and 3-tier (`E/P/S`) Apple Silicon clusters |
| **GPU Utilization** | `libIOReport.dylib` (`dlopen`) `GPUPH` active residency + `Internal Statistics` | True hardware active residency across Metal render, compute, Ray Tracing, and MetalFX; automatic `IOAccelerator` fallback |
| **Memory** | Mach `host_statistics64` + `sysctl` | Used / Total unified RAM in HUD (App + Wired + Compressed); `CTelemetry` / `machud-probe` also exposes breakdown (`Cached`) & memory pressure level |
| **Swap** | `sysctl` (`vm.swapusage`) | Used / Total swap in GB with amber warning above 2 GB |
| **Temperatures** | `AppleSMC` (8 cached die keys) | One-time discovery at launch; polls 6 spread CPU keys + 2 GPU keys per tick (no 120-key scan) |
| **Thermal State** | `ProcessInfo.thermalState` | `Nominal`, `Fair`, `Serious`, `Critical` throttling indicator |
| **Fans** | `AppleSMC` (`FNum`, `F*Ac/Mn/Mx`) | Real-time RPM; auto-detects fanless MacBook Airs, 1-fan Minis, and multi-fan Pro/Studio Macs |
| **Power** | `AppleSMC` (`PSTR`, `PHPC`) | System total watts (`Sys`) and high-power compute rail watts (`SoC`, omitted if absent; shows `N/A` where SMC omits `PSTR`) |
| **Network** | `sysctl` 64-bit `NET_RT_IFLIST2` | Live aggregate download (`↓`) and upload (`↑`) throughput across active interfaces |

## Proof

Measured live side-by-side on an **Apple M6 Mac mini** (`macOS 27.2.1`, 32 GB RAM) with both monitors visibly updating on screen (MacHUD on default `2s` interval after the `IOReport GPUPH` update):

| Metric | **MacHUD** (`2s`) | Activity Monitor |
|---|---:|---:|
| **Steady CPU** *(1-core, 20s idle / 60m+ live avg)* | **~0.20% – 0.22%** | ~2.1% *(~10× higher)* |
| **Memory** *(`phys_footprint`)* | **22 MB** | 57 MB *(67–127 MB w/ active tabs)* |
| **App Bundle Size** | **1.1 MB** | System app |
| **Full Poll Latency** *(`machud-probe --verify`, 5 runs)* | **2.5 – 4.0 ms** | — |

> Reproduce telemetry latency and Metal GPU accuracy locally: `./tests/smoke_test.sh` (CI-safe, ~2.5–4.0 ms/poll) and `.build/debug/machud-probe --verify-gpu-load` (Metal compute + 60 Hz `IOAccelerator` contention, Metal Ray Tracing, and 60 FPS paced render).

## How MacHUD Compares

| Tool | Form Factor | Permissions | Apple Silicon GPU Source | Footprint |
|---|---|---|---|---|
| **MacHUD** | Fullscreen & Game Mode floating HUD (click-through) + Desktop pin | **No `sudo`, no Screen Recording** | **`IOReport` `GPUPH`** (`IOAccelerator` fallback) | **1.1 MB `.app` · ~0.2% CPU · 22 MB** *(measured M6)* |
| **Activity Monitor** | Full GUI window | None | `IOReport` / system daemon | System app · ~2.1% CPU · 57 MB+ *(measured M6)* |
| **[Stats](https://github.com/exelban/stats)** | Menu bar (+ opt-in widgets) | No `sudo` for core | `IOAccelerator` `Device Utilization %` | 8.36 MB DMG |
| **[macmon](https://github.com/vladkens/macmon)** | Terminal TUI / JSON / Prometheus | No `sudo` | `IOReport` | 0.96 MB CLI tarball |
| **[mactop](https://github.com/metaspartan/mactop)** | Terminal TUI + `--overlay` | Core no `sudo`; **Screen Recording for `--overlay` FPS**; `sudo` for fan writes | `IOReport` | 5.05 MB CLI tarball |
| **[asitop](https://github.com/tlkh/asitop)** | Terminal CLI | **Requires `sudo`** (`powermetrics`) | `powermetrics` | Python CLI |
| **[ftop](https://github.com/Nongfsq/ftop)** | Floating glass panel (non-click-through) | Core no `sudo` (optional `sudo` helper) | `IOReport` | 1.22 MB DMG · <0.8% CPU / <30 MB *(reported; macOS 15+)* |
| **Apple Metal Performance HUD** | Built-in per-app Metal overlay | None (`MTL_HUD_ENABLED=1`) | Metal internal | Built-in (FPS & GPU ms inside Metal apps only; no CPU/temp/fan/net) |

**When to choose which:**
- Choose **MacHUD** for a minimal, always-visible, opt-in click-through floating HUD covering CPU, accurate Metal/RT GPU, memory, swap, temperatures, fans, power, and network across all apps on macOS 13+ without `sudo` or Screen Recording.
- Choose **Stats** for a menu-bar monitor (with opt-in widgets) and additional battery, disk, and Bluetooth modules.
- Choose **macmon** or **mactop** for a terminal TUI or JSON/Prometheus metrics pipeline.
- Choose **Apple's Metal Performance HUD** (alone or paired alongside MacHUD) when you specifically need per-app Metal FPS and frame-time graphs.

## Install & First Launch

### Option 1 — Download Prebuilt App *(GitHub Releases)*

1. Download the latest `MacHUD-v*-arm64.zip` (and optional `.sha256`) from [GitHub Releases](https://github.com/qvasthq/MacHUD/releases/latest).
2. *(Optional)* Verify the archive checksum:

```bash
shasum -a 256 -c MacHUD-v*-arm64.zip.sha256
```

3. Unzip and move `MacHUD.app` into `/Applications` *(required if you enable **Launch at Login**)*.
4. **Allow first launch (un-notarized build / macOS Gatekeeper):**

MacHUD is a free, MIT open-source app signed ad-hoc without a paid $99/yr Apple Developer ID notarization certificate. On macOS 15 Sequoia and newer, right-click → Open no longer overrides Gatekeeper for browser-downloaded binaries, and macOS may show *"Apple could not verify `MacHUD.app` is free of malware"* or *"`MacHUD.app` is damaged and can't be opened"*. Clear the browser download quarantine flag once using either method:

- **Terminal *(fastest · works on all macOS 13+ versions · also resolves the `"damaged"` warning)*:**

```bash
xattr -dr com.apple.quarantine /Applications/MacHUD.app
open /Applications/MacHUD.app
```

- **System Settings *(no Terminal · macOS 15+)*:**
  1. Double-click `/Applications/MacHUD.app`, then click **Done** on the Gatekeeper alert.
  2. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to *"`MacHUD.app` was blocked"*.
  3. Click **Open Anyway** again and authenticate with Touch ID or your password.
  *(If macOS shows `"is damaged"` instead of offering **Open Anyway**, run the single `xattr` command above once — the archive is not corrupted, only ad-hoc signed with a browser quarantine attribute.)*

### Option 2 — Build from Source *(~14s · Command Line Tools only · zero Gatekeeper warning)*

Prefer compiling locally rather than downloading a prebuilt binary or running `xattr`? Locally built apps never receive `com.apple.quarantine`, so macOS opens them immediately with no Gatekeeper warning. Requires only Apple Command Line Tools (`xcode-select --install`) on macOS 13+ (no full Xcode install needed):

```bash
git clone https://github.com/qvasthq/MacHUD.git && cd MacHUD
./tests/smoke_test.sh   # Verify Mach, IOKit, AppleSMC, and IOReport sensors locally
./scripts/build_app.sh
cp -R dist/MacHUD.app /Applications/ && open /Applications/MacHUD.app
```

### Uninstall

MacHUD installs no background daemons, launch agents, or privileged helpers. Disable **Launch at Login** (if enabled) and quit MacHUD from the menu bar, then delete the app and its JSON config:

```bash
rm -rf /Applications/MacHUD.app "$HOME/Library/Application Support/MacHUD"
```

## Controls

| Action | Shortcut / Gesture |
|---|---|
| Show / hide HUD | `⌃⌥H` |
| Move or click while Click-through is ON | Hold `⌥ Option` |
| Customize metrics, mode, interval (`1s / 2s / 5s`), opacity | Click `⚙️` on HUD or Menu Bar icon |
| Expand / collapse metrics | Click bottom `⌄` / `⌃` pill |
| Config file | `~/Library/Application Support/MacHUD/config.json` |

## Technical FAQ

### Does MacHUD require `sudo`, root privileges, or Screen Recording permission?
No. MacHUD reads Mach kernel counters, `IOKit`, `AppleSMC`, 64-bit BSD network interfaces, and runtime-loaded `libIOReport.dylib` entirely in user space. MacHUD intentionally does not capture per-app FPS, so it never requests Screen Recording permission.

### Why does MacHUD use `IOReport` (`GPUPH`) instead of `IOAccelerator` for GPU usage?
On Apple Silicon, `IOAccelerator`'s `PerformanceStatistics["Device Utilization %"]` resets its shared kernel counter whenever any process reads it (causing `0%` dropouts when Activity Monitor, Metal HUD, or another monitor polls concurrently) and severely undercounts Metal Ray Tracing workloads. MacHUD resolves `libIOReport.dylib` via `dlopen` to read cumulative hardware `GPUPH` P-state residency deltas with zero contention, falling back to `IOAccelerator` automatically if `GPUPH` is unavailable.

### Which Macs and macOS versions does MacHUD support?
MacHUD is designed for Apple Silicon Macs (**M1 through M6+**) running **macOS 13 Ventura or newer**, auto-detecting 2-tier (`E/P`) and 3-tier (`E/P/S`) core topologies, fanless MacBook Airs, and multi-fan Macs. All benchmarks and Metal Ray Tracing proofs above were measured on an Apple M6 Mac mini (`macOS 27.2.1`).

### Does MacHUD affect gaming FPS or benchmark scores?
MacHUD's single coalesced `.utility` efficiency-core timer uses **~0.2% of one CPU core** (`~22 MB` RAM) at the default `2s` refresh rate, and automatically suspends polling to **0% CPU** whenever the HUD is hidden, occluded, locked, or asleep.

### Does MacHUD connect to the internet, phone home, or collect analytics?
No. MacHUD runs 100% offline with zero third-party dependencies and makes zero outbound network requests (`URLSession`, `CFNetwork`, and `Network.framework` are not used anywhere in the codebase). The Network row reads local kernel interface byte counters (`sysctl` `NET_RT_IFLIST2`) only.

### Why does macOS Gatekeeper warn on the downloaded app, and why is MacHUD not notarized?
MacHUD is a free, zero-dependency MIT open-source project without a paid $99/yr Apple Developer ID subscription, so prebuilt releases are ad-hoc signed and un-notarized (which also prevents listing on official `homebrew/cask`). When downloaded from a browser, macOS flags the app with `com.apple.quarantine` and may report it as unverified or *"damaged"* on macOS 15+. Clear that single quarantine flag once with `xattr -dr com.apple.quarantine /Applications/MacHUD.app`, or audit the full C/Swift source and build locally in ~14 seconds with only Apple Command Line Tools (`./scripts/build_app.sh`) for zero Gatekeeper prompts.

## Testing

```bash
./tests/smoke_test.sh                                      # Non-destructive CTelemetry checks (CI-safe)
.build/debug/machud-probe --verify-gpu-load                # Metal compute, Ray Tracing, and 60 FPS contention proof
python3 tests/e2e/e2e_gui_test.py --fresh-install --runs 5 # Full GUI E2E (requires cliclick + Accessibility)
```

Clean build artifacts anytime: `swift package clean && rm -rf .build`

---

<div align="center">

Built for developers and Apple Silicon users who care about every millisecond and megabyte.

If **MacHUD** earns a permanent spot on your screen, consider giving it a **⭐ Star** on GitHub.

[MIT License](LICENSE)

</div>
