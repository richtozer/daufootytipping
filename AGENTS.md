# AGENTS.md

How the maintainer and coding agents (Claude Code, Codex and others) work in this repository. It is the
single source of agent instructions: `CLAUDE.md` only imports this file.

The maintainer owns product direction, reviews changes, and runs releases and production deploys.

## Workflow
- Present a plan and get the maintainer's agreement before implementing when there is a real design
  choice, the change touches Cloud Functions, security rules or deploys, or it would go against a Drift
  Guard. Otherwise go ahead.
- Keep changes scoped to the task; no drive-by refactors.
- When a hook reports issues (exit code 2) or the gate, tests or ratchet fail, investigate every
  finding. Fix failures caused by your changes and re-run the failed command. Report unrelated
  failures to the maintainer and leave them out of scope.
- Commit and create branches only when the maintainer asks.
- Prefer the `jcodemunch` MCP for symbol-level exploration when it is available; use `rg` for exact
  text, literals and config values, or when the index is stale.

## Commands

```bash
firebase emulators:start                 # Firebase emulators for development
scripts/assay-gate.sh                    # analysis gate, replaces `flutter analyze` (see Static analysis)
flutter test                             # all tests; pass a path for a single file
dart format <changed files>              # name each changed file, never a directory
node scripts/ratchet.mjs                 # drift ratchet (see Drift Guards)

# Backend tests
npm --prefix functions test              # TypeScript functions (node:test)
(cd functions_dart && dart test)         # Dart functions
(cd packages/dau_shared && dart test)    # Shared package
scripts/test-client-integration.sh       # Client classes vs the real callable server and rulesets (emulators)
```

Formatting: the repo is not uniformly formatted, so formatting a directory buries the change in unrelated
churn. If formatting a changed file also rewrites code you did not touch, say so in your summary.

### Branches, releases and deploys
`development` is where work happens; pushing `testing` builds the iOS TestFlight app via GitHub Actions;
`main` is production. `scripts/promote-to-testing.sh` promotes development → testing (on `development`,
clean tree), deploys the test web build and bumps the build number.

**Every Cloud Functions deploy is a production deploy.** Functions have no preview channel the way
Hosting does, so testers and real users share one backend, and `promote-to-testing.sh` does not deploy
them. The maintainer deploys them deliberately with `scripts/deploy-functions.sh --project <id>
[--only dart|default]`; ask before running any deploy. Keep function changes backward compatible with
the client on `main`. Client code needs no backward-compatibility layers.

## Architecture
- Flutter/Dart client on Firebase (Realtime Database, Firestore, Cloud Functions, Auth, Analytics,
  Crashlytics). Fixture downloads run only in the admin-fixture-download Cloud Function; the client has
  no local import.
- **Database-first with reactive listeners**: every state change that persists goes through Firebase,
  and Firebase streams are the source of truth for the UI.
- ChangeNotifier view models, found with `watch_it/get_it` and rebuilt with `ListenableBuilder`.

### ViewModel dependency tree
```
ConfigViewModel (root)
└── DAUCompsViewModel
    ├── GamesViewModel
    │   └── TeamsViewModel
    ├── TipsViewModel
    │   └── GamesViewModel (shared)
    └── StatsViewModel
        ├── GamesViewModel (shared)
        └── TippersViewModel (shared)

TipSubmitter (app-scoped service, registered at startup)
└── UnconfirmedTipsService
    (each tap hands it the comp's TipsViewModel and StatsViewModel to follow)

AdminCompEditor (session-scoped on DAUCompsEditPage, not in di)
├── ConfigViewModel (via CompAdminActions)
├── DAUCompsViewModel (the app's, for the comp's saved rounds)
└── GamesViewModel (its own, for the edited comp)
```

Registration order: startup services (including `TipSubmitter`) → Config → Tippers → DAUComps. Games,
Tips and Stats live on DAUCompsViewModel; `DAUCompsEditPage` creates and disposes `AdminCompEditor`.

Before changing a view model or the services it delegates to, read `docs/agents/view-models.md` for who
owns which stream and listener, and the contracts to preserve.

## Drift Guards

This app has about 200 tippers and one maintainer who does not review every change. Code that only ever
gets added to becomes a machine nobody can follow, so these rules exist to make each change leave the
codebase no more complicated than it found it.

### The ratchet
`node scripts/ratchet.mjs` compares the code with `config/ratchet-baseline.json` and runs in CI on every
push to `development`. Each number may fall but not rise:
- the length of every source file over 600 lines (a new file may not pass 600)
- `dynamic` in `lib`
- service locator calls (`di<...>`, `di.register...`) in `lib/view_models`
- Provider widgets (`ChangeNotifierProvider`, `MultiProvider`, `Consumer`, `Selector`) in `lib`

When it fails, put the new behaviour in a new service or widget, or shrink something first. When your
change lowers a number, run `node scripts/ratchet.mjs --update` and include the updated baseline in
the same change.
**Never raise a number in the baseline or change what the script counts. Only the maintainer does that:
stop and ask.**

### Rules
- **Size the solution to the app.** For a one-off operation such as a migration step or a data repair,
  prefer a short runbook step the maintainer performs over new modes, tools or automation.
- **Temporary means listed.** Anything built for a migration, a coexistence period, a platform limit or a
  deferred upgrade gets a row in `docs/temporary-mechanisms.md`, with the condition that removes it, in
  the same change.
- **Moving behaviour deletes the old path.** When behaviour moves to the backend or to another class,
  delete the old code and every branch that depended on it in the same change. Leave no stub that
  returns a constant, and no versioned names (`processV2`) alongside the original.
- **Do not patch a patch.** If a fix needs another flag, timer or retry added to logic that already has
  some, stop and propose a simpler design instead.
- **One way to wire state.** A view model or service receives what it depends on through its
  constructor. A widget finds a view model with `di<...>()` and rebuilds with `ListenableBuilder`; do not
  add `addListener` with `setState`, and do not add Provider widgets.
- **Concrete types.** Give values concrete types; reach for `dynamic` or `!` only with a stated reason.
- **Docs change with the code.** If a change makes a statement in a `.md` file false (this one included),
  fix that file in the same commit. Do not write line, file or test counts into docs.
- **Scratch output goes in `.tmp/`**, which is ignored. Do not leave logs or reports in the repo root.

## Static analysis
`scripts/assay-gate.sh` runs `assay gate` (https://assay-docs.vercel.app): assay's rules, the SDK lints
and the compiler, with no baseline. It replaces `flutter analyze`, which can exit before assay's analyzer
plugin finishes checking the root package.
- Advisory findings fail the gate, as do assay's cross-file, project-file and asset checks, which assay
  itself reports without failing.
- `analysis_options.yaml` adopts assay's `strict` preset and switches off what the code does not meet
  yet. Switching one of those back on means clearing its findings first.
- A suppression (`// ignore: <rule>`) needs a plain comment beside it giving the reason.

## Testing
- Use Mocktail; unit tests touch no real Firebase or network.
- Test a module through its public seam: `test/view_models/` for view models, `test/services/` for
  services with their own public contract or that cross a system/I/O boundary. Test extracted internal
  helpers through their owner's interface, without adding mock seams or unused constructor parameters.
- **Bugs**: before changing any code, write a regression test that reproduces the bug and show it fails;
  then fix it and show the same test passes.
- **Refactors**: first add or point to characterization tests that lock current behaviour, and run the
  gate and the relevant tests before and after.
- Put most coverage in view model and service tests; add widget tests for components that hold logic.

## Secrets
Before writing a token, key, password, certificate, `.env` value or launch argument anywhere, check
whether the file is tracked. `.vscode/launch.json`, workspace settings, scripts and committed docs count
as public unless gitignored; keep secrets in ignored local files, the keychain or environment variables.
If a secret reaches a tracked file or a commit, tell the maintainer at once and remove the secret
from tracked files. The maintainer handles credential rotation.

## Driving the running app
Run a debug build from `test_driver/main.dart` (`flutter run -t test_driver/main.dart`); `lib/main.dart`
does not enable the Flutter Driver extension, so use this entry point rather than adding another. Connect
through the `dart` MCP server (`dtd`: `listDtdUris`, then `connect`).
- Read the widget or semantics tree first and act with `flutter_driver_command` by `Key`, text or
  semantics label. Use screenshots for visual questions.
- When a widget cannot be found because it has no label, give it a `Semantics` label or a `Key`; this
  also helps VoiceOver and TalkBack users.
- After each flow, check `get_runtime_errors`.

## Done means
The analysis gate, `flutter test` and the ratchet all pass; old code the change replaced is deleted; and
any doc the change made false is fixed.

## Issues, triage and domain docs
- Issues and specs live in GitHub Issues (`richtozer/daufootytipping`) via the `gh` CLI. See
  `docs/agents/issue-tracker.md`.
- Triage uses the five canonical role labels (`needs-triage`, `needs-info`, `ready-for-agent`,
  `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.
- Domain docs use a single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root). See
  `docs/agents/domain.md`.
