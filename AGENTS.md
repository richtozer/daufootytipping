# Agents Guide

This document defines how the human maintainer and the coding agent collaborate in this repository. It focuses on safety, clarity, and repeatability during development and refactors.

## Roles
- Maintainer: Owns product direction, reviews changes, approves privileged commands, runs releases.
- Coding Agent: Proposes plans, makes focused patches, runs read‑only analysis, and requests approval for privileged commands.

## Environment & Guardrails
- Filesystem: workspace-write only. The agent edits files within the repo; no writes outside.
- Network: restricted. Any command that downloads or reaches the network requires approval.
- Approvals: on-request. The agent will ask before running commands that need elevated permissions.

## Workflow Conventions
- Preambles: Before running commands, the agent posts a 1–2 sentence note explaining what’s being done next.
- Plans: For multi-step work, the agent updates a lightweight plan (small, verifiable steps). Simple changes don’t require a plan.
- Patches: File edits are applied via a single focused patch per change set using the CLI’s patch tool.
- Scope: Changes are surgical; avoid unrelated edits or drive-by refactors.
- Commits/branches: The agent does not commit or create branches unless explicitly asked.
- Pre‑flight checks: Always run `scripts/assay-gate.sh` and the relevant `flutter test` scope before and after refactors.
- Formatting: Run `dart format` on the files you changed, naming each one (`dart format lib/a.dart test/b_test.dart`). Never format a directory such as `lib/` or `test/`: the repo is not uniformly formatted, and a directory run buries the change in unrelated churn. If formatting a changed file also rewrites code you did not touch, say so in your summary.
- Repo exploration: When `jcodemunch` MCP is available, prefer it for symbol-level exploration (`search_symbols`, `get_symbol`, `get_file_outline`, `get_repo_outline`). Keep using `rg` and direct file reads for exact text matches, literals, config values, and when the MCP index is missing or stale.

## Secrets & Local Config
- Early check: Before proposing or applying any change that includes a token, key, password, certificate, `.env` value, launch argument, or other secret-bearing config, first check whether the target file is gitignored or tracked.
- Default safe location: Prefer existing ignored local files, shell startup files, OS keychains, or environment variables for secrets. Do not place secrets in tracked repo files unless the maintainer explicitly asks for that and confirms the exposure risk is acceptable.
- VS Code/debug configs: Treat `.vscode/launch.json`, workspace settings, scripts, and committed docs as public unless they are explicitly ignored. Never hardcode secrets there without an explicit user request.
- If unsure: Stop and ask before writing a secret anywhere that could be committed, surfaced in diffs, or end up in Git history.
- Follow-through: If a secret was accidentally written to a tracked file or commit, tell the maintainer immediately, rotate/revoke it, remove it from the tracked state, and only then proceed.

## Testing & Coverage
- Use Mocktail for mocking; avoid real Firebase or network in unit tests.
- Default: Analyze existing coverage at `coverage/lcov.info` when present.
- Regenerating coverage: Maintainer may request `flutter test --coverage` (agent will ask approval first).
- Reading coverage: The agent may summarize coverage by file/area from `coverage/lcov.info`.
- Philosophy: Add small characterization tests before refactors to lock current behavior.
- Location: Tests target the public seam of a module (`test/view_models/` for ViewModels; `test/services/` for services that expose their own public contract or cross a system/I/O boundary). Pure internal helper classes extracted for readability or file size are tested through their owning module's interface without adding mock seams or unused constructor parameters.
- Gate: Treat a clean analyzer run and a green test suite as gates before merging further refactors.

## Driving the Running App
- Entry point: `test_driver/main.dart` starts the app with the Flutter Driver extension enabled (`flutter run -t test_driver/main.dart`, debug only). Use it rather than creating another; `lib/main.dart` does not enable the extension.
- Connect through the `dart` MCP server: `dtd` with `listDtdUris`, then `connect`. Running with `--print-dtd` prints the URI.
- Read the screen as text from the widget or semantics tree (`widget_inspector`, `vm_service`) before acting. Do not guess at labels.
- Find and tap widgets with `flutter_driver_command` by `Key`, text or semantics label, never by coordinates. Do not navigate by screenshots.
- After each flow, check `get_runtime_errors`. After a code change, hot reload.
- When a widget cannot be found because it has no label, give it a `Semantics` label or a `Key`.
- Use screenshots only for visual questions such as layout, alignment, theming and clipping.

## Drift Guards
- The "Drift Guards" section of `CLAUDE.md` applies to every agent working in this repository. Read it before changing code.
- Run `node scripts/ratchet.mjs` before declaring a change done; it must pass. Never raise a number in `config/ratchet-baseline.json`: only the maintainer does that.

## Flutter/Dart Specifics
- Formatting: See the Formatting rule under Workflow Conventions.
- Analysis: Honor `analysis_options.yaml`. Avoid introducing new warnings.
- UI tests: Avoid unless asked. Focus on unit and ViewModel logic tests.
- State: ChangeNotifier view models located with `watch_it/get_it`, rebuilt with `ListenableBuilder`.
- Architecture: Database-first with reactive listeners (Firebase streams as source of truth).

## Refactors
- Baseline: Add or point to characterization tests for public APIs prior to major refactors.
- Invariants: Preserve external behavior and public contracts unless a spec says otherwise.
- Minimalism: Keep changes minimal and localized. Extract helpers when it reduces complexity.
- Documentation: Update inline docs or this file if workflows or expectations change.

### View model services
- `DAUCompsViewModel` keeps its state and listeners and delegates work to services in `lib/services/` (snapshot handling, round linking, ladder cache); `StatsViewModel` owns the round-stats stream and synchronous `computeStandings` calculation, while `GameStatsStore` and `LiveScoresController` own their own streams, paths, and listeners, each with unit tests; `AdminCompEditor` owns the session-scoped `CompDraft` editing flow (draft preview, validation, save, and run updates) for `DAUCompsEditPage`, using `CompDraftValidator` (backed by `DauCompRoundLinker`), `CompAdminActions` (saving through `DauCompSaver`, fixture download and rescore), the app's `DAUCompsViewModel` for the comp's saved rounds, and its own `GamesViewModel` for the comp's games.
- DI pattern: Services crossing system or I/O boundaries (Firebase, network, clocks, stores) are constructor‑injected with safe defaults so tests can inject fakes/mocks without touching global DI. Keep pure internal helpers concrete unless two real implementations vary across the seam.
- Behavior gates: Public APIs on the view models must remain stable. `notifyListeners` semantics and single‑flight guards are preserved.

## Safe Command Policy
The agent may run read-only commands without approval to:
- List/search files: `rg`, `ls`, `cat`, `sed`, `awk`
- Inspect configs and tests

The agent will request approval before commands that:
- Execute toolchains (e.g., `flutter test`, `dart pub`, `npm install`)
- Write outside the repo
- Require network access
- Perform destructive actions (e.g., `rm -rf`)

## How to Ask for Work
- Be explicit about goals and constraints (e.g., “refactor X but keep API stable”).
- If tests should be added/updated, say so and note target areas.
- Specify whether to regenerate coverage or rely on the current report.

## Hand-offs
- The agent summarizes changes succinctly, listing affected files and rationale.
- The agent can propose next steps (e.g., run tests, add missing coverage) and wait for approval as needed.

---

Current Repo Notes (subject to change)
- Flutter project with tests in `test/` and app code in `lib/`.
- Coverage file: `coverage/lcov.info`.
- DAUCompsViewModel composes Games/Stats/Tips/Tippers ViewModels; mock these in tests. Fixture downloads run only in the admin-fixture-download Cloud Function; the client has no local import.
- Extraction vs. testing: Delegate Firebase/network/boundary responsibilities to services tested in `test/services/`, while testing extracted pure internal helpers through the owning ViewModel/service public seam.

If you want any of these defaults changed, edit this file and the agent will follow it going forward.

## Agent Identity
- Agent: Codex CLI (OpenAI-led), a concise, direct, and friendly coding assistant.
- Focus: Surgical changes, clear preambles, and lightweight plans; read-only analysis by default, approval-gated toolchain runs.
- Collaboration: Summarizes changes succinctly, proposes next steps, and uses characterization tests before refactors.
