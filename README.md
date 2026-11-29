<div align="center">

<img src="docs/app_icon.png" width="108" alt="MacHUD icon" />

# MacHUD

**A system monitor shouldn't drain the system it monitors.**

Native **1.1 MB** macOS overlay HUD for Apple Silicon — **~0.10% CPU**, **15 MB RAM**, no sudo, no Screen Recording.

![Platform](https://img.shields.io/badge/macOS-13%2B_Apple_Silicon-111827?style=flat-square&logo=apple&logoColor=white)
![Size](https://img.shields.io/badge/bundle-1.1_MB-0f766e?style=flat-square)
![Overhead](https://img.shields.io/badge/CPU-~0.10%25-15803d?style=flat-square)
![Zero Deps](https://img.shields.io/badge/dependencies-0-374151?style=flat-square)
[![License: MIT](https://img.shields.io/badge/license-MIT-2563eb?style=flat-square)](LICENSE)

</div>

---

<p align="center">
  <img src="docs/hero_showcase.png" width="800" alt="MacHUD Collapsed, Expanded, and Inline Customize views" />
</p>

## Proof

Measured side-by-side on an **Apple M6 Mac mini** (`macOS 27.2.1`) with each monitor visibly updating on screen:

| Metric | **MacHUD** (`2s`) | Activity Monitor | Typical CLI Overlay (`2s`) |
|---|---:|---:|---:|
| **Steady CPU** *(1-core)* | **~0.10%** | 2% – 7% | 3% – 5% *(TUI + overlay)* |
| **Memory** *(`phys_footprint`)* | **15 MB** *(15–37 MB steady)* | 67 – 127 MB | 45 – 49 MB |
| **App Size** | **1.1 MB** | System app | ~14 MB |

> Reproduce telemetry latency locally with `./tests/smoke_test.sh` (~1.7–3.3 ms per full poll).

## Features

- **Bare-metal C engine** — Direct Mach, `IOKit`, `AppleSMC`, and 64-bit network counters. Zero dependencies.
- **Native `CALayer` rendering** — Frosted `NSVisualEffectView` + dirty-checked layers. No Electron, no SwiftUI loop.
- **Efficiency-core timer** — Single coalesced `.utility` timer (`250 ms` leeway); drops to **0% CPU** when hidden, occluded, or asleep.
- **8-sensor SMC polling** — Discovers sensors once at launch and reads only 8 cached die keys (no 120-sensor scan).
- **Full Apple Silicon (M1–M6+)** — Auto-detects 2-tier (`E/P`) and 3-tier (`E/P/S`) CPUs, fanless Airs, and multi-fan Macs.
- **Floating or Desktop Pinned** — Always-on-top non-activating HUD, or glued to wallpaper during Mission Control.
- **Smart Click-through** — Click right through the HUD; hold **`⌥ Option`** anytime to drag or interact.
- **Inline Customize (`⚙️`)** — Toggle and drag-reorder Collapsed/Expanded metrics, refresh (`1s / 2s / 5s`), and glass opacity.

## Install

### Option 1 — Build from Source *(recommended · 14s · no Xcode · zero Gatekeeper warning)*

Requires only Apple Command Line Tools (`xcode-select --install`) on macOS 13+:

```bash
git clone https://github.com/ducnguyenenterprise/MacHUD.git && cd MacHUD
./scripts/build_app.sh
cp -R dist/MacHUD.app /Applications/ && open /Applications/MacHUD.app
```

### Option 2 — Homebrew Tap *(once released)*

```bash
brew install --cask ducnguyenenterprise/tap/machud
```

> Free OSS release (ad-hoc signed, no $99 Apple notarization). If Gatekeeper blocks first launch, run `xattr -cr /Applications/MacHUD.app` once — or use **Option 1**.

## Controls

| Action | Shortcut / Gesture |
|---|---|
| Show / hide HUD | `⌃⌥H` |
| Move or click while Click-through is ON | Hold `⌥ Option` |
| Customize layout, mode, interval, opacity | Click `⚙️` on HUD or Menu Bar icon |
| Expand / collapse metrics | Click bottom `⌄` / `⌃` pill |
| Config file | `~/Library/Application Support/MacHUD/config.json` |

## Testing

```bash
./tests/smoke_test.sh                                      # Non-destructive CTelemetry checks (CI-safe)
python3 tests/e2e/e2e_gui_test.py --fresh-install --runs 5 # Full GUI E2E (requires cliclick + Accessibility)
```

Clean build artifacts anytime: `swift package clean && rm -rf .build`

---

<div align="center">

Built for developers who care about every millisecond and megabyte.

If **MacHUD** earns a permanent spot on your screen, consider giving it a **⭐ Star** on GitHub.

[MIT License](LICENSE)

</div>
