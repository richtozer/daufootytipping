# Backend Scoring Deploy Runbook

This runbook covers the manual prerequisites for deploying the TypeScript RTDB
wrappers and Dart HTTPS scoring worker.

Do not commit actual secret values. The `.env` files referenced below are
ignored local files.

## Required Runtime Configuration

Backend scoring functions are deployed in `asia-southeast1` to match the RTDB
trigger region and avoid cross-region wrapper-to-worker calls.

`admin-fixture-download` is client/admin-app callable and enforces Firebase App
Check. Smoke test it from a valid app client or a debug-token-enabled simulator,
not with raw `curl`.

`admin-check-fixture-url` is the same kind of client/admin-app callable. It lets
the admin app validate a fixture JSON URL server-side (avoiding browser CORS
restrictions on the web build) before saving a DAUComp. Deploy it alongside
`admin-fixture-download` and `admin-scoring-rescore`, then set its deployed URL
in RTDB at `/AppConfig/adminCheckFixtureUrlURL` (see `ConfigViewModel.
adminCheckFixtureUrlURL`), mirroring how `adminScoringRescoreURL` is configured.

`backend-scoring-command` is an internal TypeScript-wrapper-to-Dart-worker HTTP
endpoint. It intentionally uses the shared `x-backend-scoring-secret` header
instead of App Check because callers are backend functions, not app clients.

The Dart worker requires:

```text
BACKEND_SCORING_COMMAND_SECRET=<shared secret>
```

The scheduled fixture-download wrapper additionally requires the deployed Dart
fixture endpoint URL:

```text
DART_FIXTURE_DOWNLOAD_COMMAND_URL=<deployed scheduled fixture download URL>
```

The TypeScript wrapper functions require:

```text
BACKEND_SCORING_COMMAND_URL=<deployed Dart backend-scoring-command URL>
BACKEND_SCORING_COMMAND_SECRET=<same shared secret>
```

## First Deployment Sequence

The TypeScript wrappers need the Dart HTTPS URL, so the first deployment is a
two-step sequence.

1. Create `functions_dart/.env` with the shared secret:

   ```bash
   BACKEND_SCORING_COMMAND_SECRET=<shared secret>
   ```

2. Build and deploy Dart functions:

   ```bash
   scripts/deploy-functions.sh --only dart
   ```

3. Find the deployed `backend-scoring-command` HTTPS URL in Firebase Console or
   with the Firebase/Google Cloud CLI.

4. Create `functions/.env` with the Dart URL and the same shared secret:

   ```bash
   BACKEND_SCORING_COMMAND_URL=<deployed backend-scoring-command URL>
   BACKEND_SCORING_COMMAND_SECRET=<same shared secret>
   ```

5. Verify local deploy prerequisite files:

   ```bash
   bash scripts/check_backend_scoring_deploy_prereqs.sh default
   ```

6. Deploy TypeScript wrappers:

   ```bash
   scripts/deploy-functions.sh --only default
   ```

After this first deployment, the Dart HTTPS URL should remain stable. Future
deployments can deploy both codebases together if the env files remain present.

## If the deploy reports "timed out after 30000ms"

`firebase deploy` can print `Task index 0 failed: timed out after 30000ms` and list several Dart functions as
failed. That means it stopped waiting for a Cloud Run operation after about 30 seconds, and rollouts of several
services at once take longer. The 30 seconds is the CLI's default wait for any long-running Google operation: its
functions deploy updates Cloud Run services without a longer one (checked up to firebase-tools 15.39.0 and its
`main` branch in December 2026), so updating the CLI does not stop it. **Treat each timeout as inconclusive, not as success and not as failure**, until the
intended revision, the endpoint's response and its permissions have been checked: in the 9 November deploys the
revisions were fine, but the services whose create had timed out were left without their public-invoker setting
and answered 403 until it was repaired. Do not run the whole deploy again; every run makes a new revision of every
service. Check the real state instead:

```bash
gcloud run services list --project dau-footy-tipping-f8a42 --region asia-southeast1 --format="table(metadata.name,status.latestCreatedRevisionName,status.latestReadyRevisionName,status.conditions[0].status)"
```

Healthy means the created and ready revisions match and the status is `True`. Then check each **new** service has
its public invoker, because the CLI adds it after the create finishes and a timeout can skip it (the symptom is a
403 from Google, or an HTML 401, instead of our JSON 401):

```bash
gcloud run services get-iam-policy <name> --project dau-footy-tipping-f8a42 --region asia-southeast1
gcloud run services add-iam-policy-binding <name> --project dau-footy-tipping-f8a42 --region asia-southeast1 --member=allUsers --role=roles/run.invoker
```

## Retries

The four TypeScript scoring triggers are deployed with retries on. When the Dart
worker answers 5xx or 429, or cannot be reached, Firebase delivers the event again,
for up to 7 days. Replays are safe: the worker skips a command it already completed.
When it skips one because another run has claimed it and not finished, the trigger
fails and is retried too, since that run may have died; a dead run stops blocking
its command after 10 minutes. A 4xx other than 429 is logged and not retried. An event that keeps failing shows as repeated errors
in the function's logs; after the cause is fixed, an admin rescore puts the comp right.

## Live-score aggregator (`liveScoreHistoryWrittenBackendScoring`)

A second TypeScript trigger, `liveScoreHistoryWrittenBackendScoring`, fires on
`/Stats/<compKey>/live_scores_backend_v1/<gameKey>/history/<entry>` and posts a
`liveScoreHistoryWritten` command to the same `backend-scoring-command` endpoint
with the same secret. The Dart worker derives the game's `current` snapshot from
`history`. It needs no new configuration.

- **Deploying** needs nothing of its own: the ordinary Dart and TypeScript deploys
  carry the worker and the trigger. Afterwards, confirm with `firebase functions:list`
  that `liveScoreHistoryWrittenBackendScoring` in `asia-southeast1` still triggers on
  `.../history/{entryKey}`.
- **Correcting a game by hand:** remove `current`, then fix or delete the bad
  `history` entry. That is an event, and with no `current` left the aggregator
  writes a fresh one from what remains.
- **Local end-to-end check** (emulators only, no network, no credentials):

  ```bash
  scripts/test-live-score-wiring.sh
  ```

## Smoke Test

Use a non-production test comp first if available.

1. POST a manual admin rescore command directly to the Dart worker:

   ```bash
   curl -i -X POST "$BACKEND_SCORING_COMMAND_URL" \
     -H 'Content-Type: application/json' \
     -H "x-backend-scoring-secret: $BACKEND_SCORING_COMMAND_SECRET" \
     -d '{"command":{"commandType":"adminRescore","compKey":"<compKey>","sourceEventId":"manual-smoke-admin-rescore","sourcePath":"/admin/backendScoring/adminRescore","scopeKey":"comp:<compKey>/all_rounds/all_tippers","commandId":"manual-smoke-admin-rescore"}}'
   ```

2. Confirm the response is `200 OK` with `"status":"completed"`.

3. Confirm the backend scoring nodes update under:

   ```text
   /Stats/<compKey>/round_stats_backend_v1
   /Stats/<compKey>/game_stats_backend_v1
   /Stats/<compKey>/scoring_status
   /Stats/<compKey>/scoring_idempotency_backend_v1
   ```

4. Trigger one normal client tip write and confirm the TypeScript wrapper calls
   Dart by checking:

   ```text
   /Stats/<compKey>/scoring_idempotency_backend_v1/<eventId>
   /Stats/<compKey>/round_stats_backend_v1/<round>/<tipperId>
   ```
