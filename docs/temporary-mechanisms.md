# Temporary mechanisms

Anything built to be removed later is listed here with the condition that removes it. Add an entry in
the same change that adds the mechanism, and delete the entry in the change that removes it. The list is
reviewed each off-season.

A mechanism is temporary if it exists for a migration, a coexistence period, a platform limit or a
deferred upgrade, and the code would be simpler without it.

| Mechanism | Where | Remove when |
| --- | --- | --- |
| TypeScript Realtime Database and scheduled triggers that hand their work to the Dart HTTPS functions | `functions/src/` | Firebase supports Realtime Database and scheduled triggers for Dart functions in production. See `DESIGN-backend-scoring-wrapper-dart.md`. |
| What remains for data a 1.4.x client wrote: ordering a device-token entry with a local time and no `Z` (`_entrySeq` in `device_tokens.dart`), ordering a live-score history entry by `submittedTimeUTC` text or push key (`live_score_aggregate.dart`), the old verbose tip shape and the `authuid`, `email` and `logon` indexes in the R2 rules | `functions_dart/lib/`, `config/database.rules.r2.template.json` | Each as `DESIGN-database-rules-phase4.md` section 13 says: the token entries once the 30-day stale-token cleanup has removed the last one, the live-score ordering once no game that could still be aggregated holds a 1.4.x entry, the rules with the next rules deploy. |
| `deprecated_member_use: ignore` for the whole app | `analysis_options.yaml` | The dependencies named beside it in that file no longer bind to `package:flutter/material.dart` types, so the app can move to `material_ui`. |
| `prefer_initializing_formals: false` | `analysis_options.yaml` | The existing constructors are migrated. |
| Golden images are not compared on CI runners (`SKIP_GOLDEN_COMPARISON`) | `test/flutter_test_config.dart`, `.github/workflows/checks.yml`, `.github/workflows/android-play.yml` | Golden tests render the same pixels on a runner as on the Mac, for example by generating the goldens on the runner. |
| Firestore `tipLogs` to `tipLogs2` migration script | `tools/firestore/migrate_tip_logs_to_tip_logs2.js`, `migrate:tiplogs` in `package.json`, its section in `README.md` | The owner confirms the old `tipLogs` collection is migrated or no longer wanted. |
| Comparison of backend scoring with the retired client-computed `round_stats_v3` and `game_stats_v3` | `scripts/compare_backend_round_stats.mjs`, its test, `compare:backend-scoring` in `package.json` | Those two nodes are deleted from the database, or the owner no longer wants the comparison. |
| Files that only re-export `dau_shared` | `lib/models/` (every file but `league.dart`, which also adds the league colours), the re-exports in `lib/services/`, the first line of `lib/constants/paths.dart` | The app imports `package:dau_shared` directly. |
| iOS builds on the `xcode-27` preview runner, selecting Xcode 27.3 or 27.2 by name | `.github/workflows/ios-testflight.yml` | `macos-latest` ships Xcode 27.2 or later as its default, so the job can go back to `macos-latest` and the image default. |
