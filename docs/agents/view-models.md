# View Models and Their Services

Who owns which state, stream and listener. Read this before changing a view model or the services it
delegates to. The dependency tree and registration order are in `AGENTS.md`.

## Ownership

- `DAUCompsViewModel` keeps its state and listeners and delegates work to services in `lib/services/`
  (snapshot handling, round linking, ladder cache).
- `StatsViewModel` owns the round-stats stream and the synchronous `computeStandings` calculation;
  `GameStatsStore` and `LiveScoresController` own their own streams, paths and listeners, each with unit
  tests.
- `AdminCompEditor` owns the session-scoped `CompDraft` editing flow (draft preview, validation, save, and
  run updates) for `DAUCompsEditPage`, using `CompDraftValidator` (backed by `DauCompRoundLinker`),
  `CompAdminActions` (saving through `DauCompSaver`, fixture download and rescore), the app's
  `DAUCompsViewModel` for the comp's saved rounds, and its own `GamesViewModel` for the comp's games.

## Contracts

- Services that cross a system or I/O boundary (Firebase, network, clocks, stores) are
  constructor-injected with safe defaults so tests can inject fakes without touching global DI. Keep pure
  internal helpers concrete unless two real implementations vary across the seam.
- Public view model APIs stay stable; `notifyListeners` semantics and single-flight guards are preserved.
