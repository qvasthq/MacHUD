# MacHUD (product repo)

A native macOS overlay HUD for Apple Silicon that monitors the system without draining it (about 1 MB bundle, about 0.1 % CPU,
no sudo, no Screen Recording). Swift package: `Sources/`, `scripts/`, `tests/`. MIT, remote `qvasthq/MacHUD` (starts private until
Dean approves public; not created yet).

## Commands
- Build the app: `./scripts/build_app.sh` (output in `dist/MacHUD.app`; needs Command Line Tools, macOS 13+).
- Smoke test (CI-safe): `./tests/smoke_test.sh`.
- GUI verification on this Mac: drive the HUD with `agent-desktop --headed` (take lock `mac-screen` first; `cliclick` was
  uninstalled 2026-11-29). Note: `tests/e2e/e2e_gui_test.py --fresh-install --runs 5` still invokes `cliclick` directly and needs
  porting to `agent-desktop` (or reinstalling `cliclick` with Dean's OK) before running here.
- Clean: `swift package clean && rm -rf .build`. `dist/` and `.build/` stay ignored.

## Rules
- Build and test before every commit. README numbers are re-measured on this Mac before they change.
- Publishing is a ship and needs Dean's approval. Working context (STATUS, HANDOFF, DECISIONS, research) lives in the office:
  `/Volumes/Working/studio/workshops/machud/AGENTS.md`. Studio rules: `/Volumes/Working/studio/AGENTS.md`.
