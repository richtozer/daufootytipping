# Temporary mechanisms

Anything built to be removed later is listed here with the condition that removes it. Add an entry in
the same change that adds the mechanism, and delete the entry in the change that removes it. The list is
reviewed each off-season.

A mechanism is temporary if it exists for a migration, a coexistence period, a platform limit or a
deferred upgrade, and the code would be simpler without it.

| Mechanism | Where | Remove when |
| --- | --- | --- |
| TypeScript Realtime Database and scheduled triggers that hand their work to the Dart HTTPS functions | `functions/src/` | Firebase supports Realtime Database and scheduled triggers for Dart functions in production. |
| `deprecated_member_use: ignore` for the whole app | `analysis_options.yaml` | The dependencies named beside it in that file no longer bind to `package:flutter/material.dart` types, so the app can move to `material_ui`. |
| Gate running `assay gate` instead of `flutter analyze` | `scripts/assay-gate.sh` and its steps in `.github/workflows/checks.yml` and `.github/workflows/android-play.yml` | `flutter analyze` reliably waits for the `assay` analyzer plugin to finish all package contexts before exiting. |
| `prefer_initializing_formals: false` | `analysis_options.yaml` | The existing constructors are migrated. |
| Golden images are not compared on CI runners (`SKIP_GOLDEN_COMPARISON`) | `test/flutter_test_config.dart`, `.github/workflows/checks.yml`, `.github/workflows/android-play.yml` | Golden tests render the same pixels on a runner as on the Mac, for example by generating the goldens on the runner. |
| Firestore `tipLogs` to `tipLogs2` migration script | `tools/firestore/migrate_tip_logs_to_tip_logs2.js`, `migrate:tiplogs` in `package.json`, its section in `README.md` | The owner confirms the old `tipLogs` collection is migrated or no longer wanted. |
| Files that only re-export `dau_shared` | `lib/models/` (every file but `league.dart`, which also adds the league colours), the re-exports in `lib/services/`, the first line of `lib/constants/paths.dart` | The app imports `package:dau_shared` directly. |
| `/Placeholders`: the old account id the R2 migration found on a tipper who had not signed in since, so that tipper can still link to their record | `/Placeholders` in the database, `placeholdersPath` and its readers in `functions_dart/lib/identity/link_or_create.dart`, `admin_merge_tippers.dart` and `claims.dart` (`auditedPlaceholder`) | Every entry is gone (linking or merging a tipper removes theirs), or the owner decides the remaining tippers will not return and deletes the node. |
| A round's stored `roundEndDate` capped at one second before the next round's start, so apps that placed games by the stored end (before build 713) cannot see rounds overlap. The end itself stays: the completed-round check, the app badge window and the final round's boundary read it. | `_roundEnd` in `packages/dau_shared/lib/services/fixture_import_applier.dart` (the `nextRound` cap) | `AppConfig/minAppVersion` keeps out every app before build 713. Met since it became 1.4.2: the cap can go once nothing else is found to rely on it. |
| iOS builds on the `xcode-27` preview runner, selecting Xcode 27.3 or 27.2 by name | `.github/workflows/ios-testflight.yml` | `macos-latest` ships Xcode 27.2 or later as its default, so the job can go back to `macos-latest` and the image default. |
