# Repository Guidelines

## Project Structure & Module Organization

- `src/` and `include/` contain the ESP32 Arduino firmware. Keep BLE, networking, protocol/security, and gate control responsibilities in their existing modules.
- `mobile_app/lib/` contains the Flutter UI and services; `mobile_app/scripts/` patches generated Android/iOS platform files.
- `tools/monitor/` is a read-only USB telemetry dashboard and GPIO simulator. `tools/web-controller/` is a separate browser control app; keep its controls and credential handling out of the monitor.
- `docs/` contains hardware wiring guidance. `platformio.ini` defines the firmware target; `.github/workflows/` contains CI workflows.
- There are currently no committed test directories or hardware assets. Add tests alongside the relevant app or firmware work when practical.

## Build, Test, and Development Commands

- `pio run` — compile firmware for the configured `esp32dev` board.
- `pio run --target upload` — flash a connected ESP32; `pio device monitor` — open its 115200-baud serial log.
- `cd mobile_app; flutter pub get` — resolve app dependencies.
- `cd mobile_app; flutter analyze` — run Dart static analysis; `flutter test` — run Flutter tests.
- `.\tools\web-controller\run.ps1` — start the standalone browser app at `http://localhost:8766`.
- `py tools/monitor/serial_monitor.py` — start the read-only GPIO monitor at `http://127.0.0.1:8765`.
- To prepare native app folders, run `flutter create .` from `mobile_app/`, then `python scripts/configure_platforms.py` there. Review generated platform changes before committing.

## Coding Style & Naming Conventions

Use the existing module boundaries and keep changes focused. C++ uses four-space indentation, `PascalCase` types, and `camelCase` methods/variables; constants and GPIO configuration use uppercase names. Dart follows `dart format` conventions, with `PascalCase` classes and `lowerCamelCase` members. Run `dart format lib` and `flutter analyze` for app changes. Keep BLE UUIDs, command IDs, packet formats, and status fields synchronized between firmware and `mobile_app/lib/services/gate_connection_service.dart`.

## Testing Guidelines

No automated firmware test suite or coverage threshold is currently configured. For firmware changes, compile with `pio run`; changes involving pins, relay polarity, sensors, or timing also need hardware validation. For app changes, run `flutter analyze` and `flutter test`; add focused tests under `mobile_app/test/` for new parsing or behavior where feasible. Do not treat a successful compile as proof of physical lock safety.

## Commit & Pull Request Guidelines

The available history contains one broad, descriptive commit, so no established convention can be inferred. Use concise imperative subjects, such as `Add BLE reconnect handling`. Pull requests should explain behavior and hardware impact, list build/analyzer/test results, link related issues, and include screenshots for visible UI changes. Call out configuration or wiring changes explicitly.

## Distributed Work & Review Workflow

For multi-agent tasks, Codex is the coordinator and final reviewer. Delegate small, well-scoped implementation tasks to available smaller Copilot or Antigravity models; reserve larger models for substantial design work or independent review. Define architecture and security decisions before delegating work that depends on them.

Copilot and Antigravity must each work in a separate Git worktree and feature branch. They must not edit Codex's managed branch or merge their own changes. Ask each worker to return its branch/worktree, a concise change summary, relevant build or analysis results, and known risks, then request integration into the branch managed by Codex. Keep tasks isolated to avoid overlapping file edits.

Codex reviews every proposed change against the request, repository guidance, security implications, and available build/analyzer results. Resolve conflicts and request revisions as needed. Merge or cherry-pick only after review passes; otherwise leave the change unmerged and explain why. The coordinator owns final integration and the user-facing completion report. If a requested local agent, worktree, or integration capability is unavailable, state that limitation and continue with the available workflow rather than implying delegation occurred.

For a single small change, work directly in the current branch and review the diff before reporting completion. Use separate worktrees when work is delegated or can proceed independently.

## Security & Configuration Tips

Never commit real PINs, Wi-Fi credentials, MQTT credentials, or device secrets. Treat protocol and authentication changes as coordinated firmware/app updates. Validate relay polarity and fail-safe/fail-secure settings against the actual lock before powering it.
