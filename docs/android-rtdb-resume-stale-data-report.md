# Android Realtime Database Resume Staleness

**Status:** Unresolved, with successful instrumented reproductions and completed independent review. Builds 708 and 709 captured the failure on a physical Pixel and showed that only a new Android process restored synchronization. The next candidate adds a manually started secondary Firebase client experiment only; no further recovery behavior has been selected.

**Report updated:** 20 October 2026 (two iOS observations were added; every other section is as of 7 September 2026)

**Instrumentation retired:** 12 November 2026. The in-app recorder, probes, native logging switch, admin diagnostics page, build flag and probe script described below have been removed. Their descriptions remain in this report as historical evidence; they are no longer testing instructions for the current client.

**`GameTipViewModel` retired:** 15 December 2026 (issue #23). The per-card view model this report describes, including its post-season decision not to listen to the games, no longer exists. Each tips card now reads its game and tip as the tips page rebuilds it, and tip saving lives in `TipSubmitter`. Its descriptions below are historical.

**iOS root cause confirmed (20 October 2026).** The phone's own log shows the mechanism for the 20 October stall: an App Check token refresh failed at resume because the network was not ready, the database server then killed the connection with `Invalid appcheck token`, and the native client never reconnects after a server kill. See *iOS root cause: confirmed from the device log*. Android has the same outward signature and the same kill mechanism in its client, but no native Android log has been captured, so Android is not yet confirmed.

**iOS (earlier notes, superseded by the above for 20 October):** two observations now share this report's central signature (a retained process stopped getting acknowledgements from the Realtime Database and only a new process recovered): one uninstrumented on 19 October 2026, and one on 20 October 2026 with the diagnostics running (*iOS observation 2*). The resume diagnostics run on iOS as well, observing only. The second trace is consistent with the Android signature but cannot confirm it, because the recorder does not log writes and stops watching the connection about half a second after each resume.

**Testing after 6 September 2026:** the comp closes and organic score changes stop, but the defect remains fully reproducible using self-authored writes to a dedicated test node or test competition. One boundary does break: cards constructed after the final round completes never subscribe to games updates, so the widget-level check silently stops being meaningful — most importantly after a cold start. Read *Post-season testing* before designing the next reproduction.

## Executive summary

After the app remains in the background for an extended period, an Android client can resume with stale Firebase Realtime Database (RTDB) state and continue displaying it. An instrumented release build reproduced the fault on a physical Google Pixel after an approximately 11-hour-51-minute background interval. The affected Friday fixtures had no crowd-sourced scores, the iOS client already showed the finalized official scores, and the Pixel continued to show missing official results.

The retained trace shows that the lifecycle handler ran, but `/.info/connected` remained `false`. Each resume pipeline exhausted all three 10-second `goOffline()`/`goOnline()` reconnect waits and then executed the fixture `get()`. Those reads returned the stale persisted snapshot in 18-50 ms, which `GamesViewModel` applied and the Tips widgets rendered correctly. Eight resume pipelines, a confirmed external `/AppConfig` probe, normal foreground use, and an Android Airplane-mode network transition did not refresh the games data.

After a Settings-level **Force stop**, a new process first emitted the same stale persisted games snapshot, then received the finalized server snapshot about 2.14 seconds later. This is the first captured stale-to-fresh comparison. It rules out the lifecycle gate, model application, and widget presentation as the primary failure in this reproduction, and narrows the problem to games-path synchronization state retained by the old Android process.

This is now confirmed to persist after both resume-related fixes:

1. Build 700 added an explicit fixture read when the app resumed.
2. Build 702 added an Android-only RTDB transport restart, waited for `/.info/connected`, and then performed the same fixture read.

Both approaches are covered by unit tests, but neither has demonstrated the required stale-to-fresh transition on a physical Android device after a long background interval. No further fix should be attempted until the next investigation establishes which part of the runtime path is failing.

## Field reports

### Original report against build 700

- Wake an Android client that had been in the background.
- The UI was immediately rendered from stale RTDB data.
- The client did not appear to receive or process newer backend data that should have refreshed the UI.
- Build 700 behaved the same as the versions before the first resume fix.

### Earlier report after the Android reconnect fix

- Device: physical Google Pixel.
- Background duration: several days.
- On resume, the Tips page continued to show live/interim scores for Saturday's games.
- At the same time, the iOS app showed the finalized fixture scores for those games.
- The Android app did not self-correct through normal use.
- Force-quitting and reopening the Android app loaded the finalized state.

The exact Android build number, Pixel model, Android version, battery-optimization settings, and background duration were not captured in that earlier report. The later instrumented reproduction below captured the build and background interval, but the Pixel model variant, Android version, and battery/background-restriction settings remain to be recorded.

### iOS observation — 19 October 2026

A single, uninstrumented observation, recorded because it shares the central signature of this report: a retained process stopped getting acknowledgements from the Realtime Database, and only a new process recovered. The earlier reports above found iOS healthy, including after long background intervals, so this is the first sign that iOS may be affected. It is one data point, with differences from the Android reproductions (listed below), and proves nothing yet. All times are UTC.

- **Device and app:** iPhone 16 Pro (iPhone17,1), iOS 27.2 (24B5110a). Release build `1.4.1+713` from commit `a187f5f`, development-signed and installed over the store build. **No resume diagnostics** were present: the recorder ran on Android only at that time.
- **Healthy period:** the build made successful backend calls from 16:57Z. The last database writes before the stall were admin edits to a test tipper at 17:16:13Z and 17:17:09Z, each accepted within seconds.
- **The stall:** at 18:02:00Z (the tip's own timestamp), about 45 minutes after that write and an unknown time after the app was last in the foreground, a god-mode tip was submitted. The app showed a spinner and no error. Production still had no such write at 18:05:35Z or 18:07:27Z.
- **Recovery:** the app was force-quit and reopened. The write reached the server at about 18:08:58Z, when the tip-written backend functions ran, so the new process replayed the persisted write. The server accepted it, which rules out a rules rejection.
- **Afterwards:** in the same build, a second tip from the new process at 18:15:07Z reached the server within about six seconds.

**Not captured:** whether the app had been in the background and for how long; `/.info/connected` or any native connection state; the phone's network conditions; App Check state. The build was development-signed, a difference from the store-signed Android reproduction that cannot be excluded.

**Observations about the code (not conclusions):**

- On resume, iOS runs only the one-off games read. The RTDB transport restart is Android-only (`AppResumeDataRefresher.refresh`).
- Tip submission awaits the server acknowledgement with no timeout (`GameTipViewModel.addTip`), so a stalled connection shows as an endless spinner. The Firestore tip-log step runs after the acknowledgement, so it is lost if the process is killed first.

**Next:** diagnostics build `1.4.1+713.1`, built with `ANDROID_RESUME_DIAGNOSTICS=true`. The recorder now runs on iOS and only observes (process ids carry the platform name, for example `iOS-…`; the resume reconnect stays Android-only, so this shows what an unmitigated iOS process does). Protocol: background the app for a long interval, resume it, open Profile, admin functions, Resume diagnostics and note `/.info/connected`, try a tip or another write, then export the log chunks. Compare with the Android signature: the connection state stays `false`, reads return from cache within milliseconds, and only a new process recovers.

### iOS observation 2 — 20 October 2026 (diagnostics running)

The first iOS observation with the recorder on. All times are UTC. Device and build: the same iPhone 16 Pro, diagnostics build `1.4.1+713.1` (release mode, `ANDROID_RESUME_DIAGNOSTICS=true`).

**What happened.** An administrator edit (a tipper's role, one field) was saved on the phone. The edit screen stayed on its busy indicator and refused to close. The server still held the old value at 12:05:42Z. The app was force-quit and reopened (new process at 12:06:53Z); by 12:07:16Z the server held the new value. The write was queued on the device and delivered by the new process, as on 19 October. The exact moment of the Save is not recorded: the recorder does not log writes. It was between the resume at 11:55:05Z and 12:05:42Z.

**The trace (four processes).** Process `iOS-1792493547651526` ran from 10:52:28Z to 12:06:51Z, 74 minutes, suspended and resumed 11 times, each after 1 second to 25 minutes in the background. At each resume the recorder watches `/.info/connected` until the resume pipeline ends, then cancels the watch.

| Resume | Background before | First state | Reconnect seen | Pipeline `get()` took |
|---|---|---|---|---|
| 1 (10:56:01) | 38 s | false | **yes, 157 ms** | 113 ms |
| 2 (11:21:05) | 25 min | false | no | 14 ms |
| 3 (11:21:52) | 3 s | true | (already) | 15 ms |
| 4 (11:26:03) | 3 min 45 s | false | no | 16 ms |
| 5 (11:31:55) | 5 min 18 s | false | **yes, 305 ms** | 12 ms |
| 6 (11:35:38) | 3 min 42 s | false | no | 16 ms |
| 7 (11:47:23) | 1 s (after 11 min in the foreground) | true | (already) | 12 ms |
| 8 (11:48:34) | 43 s | false | no | 8 ms |
| 9 (11:55:05) | 6 min 30 s | false | no | 16 ms |
| 10 (12:03:55) | 8 min 27 s | false | no | 10 ms |
| 11 (12:05:21) | 21 s | false | no | 15 ms |

In the two processes that were fresh, the connection was normal: process `iOS-1792488512083135` showed `true` 18 ms after its only resume check (09:38:58Z, after 10 minutes in the background); the process started at 12:06:53Z showed `false` then `true` 222 ms later (12:08:14Z).

**What it shows.**
- Nine of the eleven resume checks in the long-lived process began disconnected, which is normal for iOS after backgrounding. In only two (resumes 1 and 5) did the recorder see the reconnect, within 157 and 305 ms. In the other seven no reconnect was seen in the roughly half second the recorder watches, and the three checks nearest the Save (9, 10 and 11) were among them.
- In those seven, the pipeline's `get()` returned in 8 to 16 ms and the pipeline reported `fixture_refresh_completed` as a success. With the SDK reporting disconnected, that read is the local cache (a disconnected `get()` falls back to it). Latency alone does not prove this, because the connected resumes 3, 5 and 7 also took 12 to 15 ms (only resume 1 took 113 ms, a real round trip). The pattern matches the *Executive summary*: the pipeline reports success whether the read was fresh or stale.
- The pending write was still undelivered at 12:05:42Z, 21 seconds after the last resume check, and had been delivered by 12:07:16Z, within 23 seconds of the new process starting. How long it had been pending before 12:05:42Z is not known.
- The connection does recover by itself at other times: resumes 3 and 7 found it already `true`. This process was not permanently dead, which differs from the Android reproductions, where the state stayed `false` through eight pipelines.

**What it does not show.** The recorder stops watching about 0.5 s after each resume, so the time to reconnect, or whether it happened, is unknown for the seven. Writes are not logged, so the Save's start time, its elapsed time and its connection state at issue are not known. One process, one device, development-signed, one OS beta. Not tested: whether the stall depends on the length of the background interval (the failing resumes had 21 s to 25 min; nothing here separates them from the two that recovered).

**Status of the next steps (20 October 2026).** The root cause was then confirmed from the device log (next section), which withdraws step 2. Steps 1 and 3 were built and installed on the iPhone as diagnostics build `1.4.1+713.2` (commit `13b90c6`). Step 2 (the iOS reconnect experiment) has not been started. New log records to look for: `sdk_connection_changed` (every change of the SDK connection state, with how long the previous state lasted, independent of any resume), and `rtdb_write_started`, `rtdb_write_still_pending` (at 10, 30, 60 and 120 s), `rtdb_write_completed` and `rtdb_write_failed` for tip submissions and admin tipper edits. The admin edit screen and tip submission now stop waiting after 15 s and say the change is queued, in every build. The Profile button is now "Resume diagnostics".

**Candidate next steps (as written on 20 October, before they were built):**
1. Instrument, observing only: log each RTDB write's start, completion and elapsed time with the connection state at issue (tipper edit and tip submission first); keep the connection watch running until `true` or 120 s after each resume and log the time to reconnect. This turns the next stall into direct evidence.
2. If that confirms the stall, try the Android-style restart (`goOffline()` / `goOnline()` and wait for `/.info/connected`) on iOS behind the diagnostics flag. The Android version of this has not been shown to work, so treat it as an experiment, not a fix.
3. Independently of the cause, bound the user-visible wait: a time limit on the admin edit screen's save (it currently blocks leaving while busy, with no timeout) and on tip submission, with a "queued, will apply when the connection recovers" message.

### iOS root cause: confirmed from the device log — 20 October 2026

The 20 October stall is explained by the iPhone's own unified log, collected afterwards with `sudo log collect --device-udid <udid> --last 6h` (the archive covered 09:17 to 15:17 UTC; the matching lines are kept, git-ignored, in `test/data/ios-stall-2026-10-20-firebase-log-lines.log`). Times are UTC. The app process id in the log (`Runner[3593]`, 10:52:27 to 12:06:52) is the long-lived process in the table above. The archive holds exactly one token failure and one kill.

| Time | Source | Event |
|---|---|---|
| 11:47:23 | app trace, resume 7 | connection `true` |
| 11:48:33.1 | FirebaseAuth `I-AUT000018` | `Error getting App Check token; using placeholder token instead`: `NSURLErrorDomain -1005` "The network connection was lost" on `generateAppAttestChallenge` for the production iOS app |
| 11:48:34.256 | app trace, resume 8 | attempt starts, connection `false`, no reconnect |
| 11:48:34.6 | FirebaseDatabase `I-RDB034005` | `connection was forcefully killed by the server. Will not attempt reconnect. Reason: Invalid appcheck token` |
| 11:48:34 to 12:06:51 | app trace, resumes 9 to 11 | never reconnects; the admin edit hangs; force-quit at 12:06:51; the new process delivers the queued write |

**The chain.** Resume at about 56 minutes of process age (token lifetime 3600 s; the SDK refreshes ahead of expiry) means a refresh is due, the network is not ready so the refresh fails, a placeholder token is used, enforcement on the database rejects it, the server kills the connection, and that client stays dead. The token was not necessarily expired: a refresh was due and failed. The one-hour lifetime sets how often that exposure arises; it is not the defect.

**Why nothing recovers it** (iOS SDK source in the build checkout, `FPersistentConnection.m` and `FIRDatabaseConnectionContextProvider.m`). A server `kill` adds the interrupt reason `server_kill`; the SDK only reconnects when there are no interrupt reasons; `goOnline()` removes only its own reason. So `goOffline()`/`goOnline()` and Airplane mode cannot recover the client; only a new process does. A failed App Check fetch is logged and the connection is opened anyway, because enforcement is the backend's job. Queued writes stay on disk and are delivered by the next process. This is the signature recorded for Android in the 4 to 5 September reproduction (three `goOffline()`/`goOnline()` cycles did not help), so it was in the data from the start.

**Native wake precedes Dart.** The failed refresh began about 0.3 s before the first Dart lifecycle event and about 1.2 s before the resume attempt was recorded. The SDK wakes and reconnects on its own before the app's Dart code can act, so a fix that waits for `AppLifecycleState.resumed` is too late. The database has to be held offline already when the app is backgrounded.

**What this does not prove.**
- It is confirmed for this one iOS occurrence. Android is unconfirmed. The Android client has the same `server_kill` interrupt reason, the string `Invalid appcheck token`, and an `INVALID_TOKEN_THRESHOLD` of 3 (read from the `firebase-database` 22.0.1 library on the build machine; how the threshold is used was not read), but no Android native log exists.
- The Auth line proves the shared App Check provider failed at that moment. It does not strictly prove the database used that exact placeholder; the server's `Invalid appcheck token` independently shows it received an invalid one.
- The recorder cannot see App Check token state. Only a native log shows this failure.

**Set aside after checking the code.** Three explanations offered during the investigation do not apply here. (1) `FirebaseApp.configure()` in `AppDelegate.swift`: the call is not there (removed in September 2024). (2) Persistence setting order: on iOS the first plugin call caches the database instance and later `setPersistenceCacheSizeBytes` calls return early, which is why iOS needs `setPersistenceEnabled` first (and means iOS probably runs at the default cache size), but `setLoggingEnabled` is a static call, Android re-applies settings on every call, and persistence demonstrably works in the diagnostics builds (a cold-start games snapshot arrived 131 ms after process start). (3) Starting the database before App Check is activated: the SDK asks for a token on every connection attempt, so the order does not strand it. None of these explains the stall, and none should be bundled into the fix.

**Mitigations, in order (decided 20 October; separate changes so the effect of each is visible).**
1. Reversible TTL increase: raise the iOS App Attest token lifetime from 1 hour to 7 days in the Firebase console. This reduces how often a refresh falls due at a resume, so it reduces the exposure but does not remove the race, and it lengthens the useful life of a stolen token. It doubles as an A/B test.
2. Foreground connection-loss notice, because a killed client cannot recover itself: when `/.info/connected` stays false in the foreground, tell the user to restart the app.
3. Capture a native Android log at the next stale occurrence (plug the Pixel in before force-stopping; `adb logcat -d`), to confirm or rule out the same cause there.
4. Design and test, separately, the durable fix: hold the database offline while the app is backgrounded (after a short grace so in-flight tip writes finish), and on resume force-refresh the App Check token, with retry, before allowing the database online. The first iOS experiment listed below (an iOS `goOffline()`/`goOnline()` on resume) is withdrawn: it cannot clear a server kill.

## Instrumented physical-Pixel reproduction — 4-5 September 2026

### Test conditions

- Device: physical Google Pixel; exact model and Android version were not recorded.
- App: release-mode diagnostic build `1.4.0+708`.
- Process under test: `android-1788527640452948`.
- RTDB competition key: `-OlgMBuUZb3lUFu-MqNC`.
- App process started: `2026-09-04T13:14:00.554113Z`.
- App backgrounded: `2026-09-04T13:14:45.411667Z`.
- First failing resume: `2026-09-05T01:05:39.962459Z`, approximately 11 hours 51 minutes later.
- The reporter stated that the Friday games had finalized approximately nine hours before observation.
- The iOS client showed finalized scores at the same time.
- The affected games had no crowd-sourced/live scores. This removed live-score reconciliation as a possible source of the stale presentation.

The principal affected fixtures in the trace were:

| Game key | Stale Android value | Final value after cold start |
| --- | --- | --- |
| `nrl-27-198` | official scores `null` / `null` | `20` / `24` |
| `nrl-27-199` | official scores `null` / `null` | `50` / `20` |
| `afl-26-212` | official scores `null` / `null` | `107` / `74` |

### Controlled sequence and observations

| Step | Action | Observation |
| --- | --- | --- |
| 1 | Resume the long-backgrounded Pixel and inspect the Tips page. | The games were rendered as `startedResultNotKnown`, with null official and displayed scores and `liveScoreCount: 0`. |
| 2 | Allow the build-708 resume pipeline to run without intervention. | `/.info/connected` reported `false`; three reconnect attempts each timed out after 10 seconds; the fallback games `get()` returned stale values in 26 ms and reapplied them. |
| 3 | Repeat foreground/background captures while preserving the process. | The same pattern repeated. Across the complete experiment, eight resume pipelines in the old process made 24 timed-out reconnect attempts. None logged `connected: true` or a fresh games-listener snapshot. |
| 4 | Load/refresh a current web page in Chrome, return to Dau, and wait. | The Tips scores remained stale. The general-network check was not separately instrumented in the Dau trace, so its result relies on the reporter's execution of the workflow. |
| 5 | Add an inert `resumeProbe` child under `/AppConfig` from the backend while the Pixel remained on the stale Tips page. | At the exact confirmed probe timestamp, `2026-09-05T01:25:52Z`, all Tips game widgets rebuilt with no resume attempt or games-model notification. They rendered the same stale values. The diagnostic build did not log ConfigViewModel snapshots directly, so attribution to the probe is timestamp correlation, albeit confirmed by the reporter. |
| 6 | Turn Airplane mode on for 10 seconds, turn it off, restore connectivity, background and reopen Dau, and wait. | Two further resume attempts still reported `connected: false`, exhausted all reconnect retries, received no games-listener event, and returned the stale games snapshot from `get()` in 27 ms and 26 ms. |
| 7 | Force-stop Dau through Android Settings without clearing cache or storage, then relaunch it. | A new process was created. It first rendered persisted stale data, then received and rendered the finalized scores roughly two seconds later. |

The repeated old-process fixture reads were extremely fast despite the SDK reporting disconnected. Representative completions were 18-50 ms, including 26 ms on the first captured failure, 27 ms after the network transition, and 50 ms immediately before force stop. That timing, the absent connection event, and the unchanged values are consistent with cache fallback rather than a successful server round trip.

All eight old-process attempts had the same connection and data outcome:

| Attempt | Started UTC | Failed reconnects | `connected: true` observed | Approx. games `get()` time | Affected scores returned |
| --- | --- | ---: | --- | ---: | --- |
| 1 | `01:05:39.962` | 3 | No | 26 ms | null / null |
| 2 | `01:07:28.446` | 3 | No | 31 ms | null / null |
| 3 | `01:15:36.653` | 3 | No | 25 ms | null / null |
| 4 | `01:20:01.218` | 3 | No | 20 ms | null / null |
| 5 | `01:23:39.950` | 3 | No | 18 ms | null / null |
| 6 | `01:31:10.324` | 3 | No | 27 ms | null / null |
| 7 | `01:32:37.188` | 3 | No | 26 ms | null / null |
| 8 | `01:36:26.275` | 3 | No | 50 ms | null / null |

### Decisive cold-start boundary

Immediately before force stop, the old process completed resume attempt 8:

```text
01:36:26.274Z  attempt_started (old process)
01:36:26.285Z  sdk_reported_connection_state: false
01:36:59.818Z  third reconnect timed out; retries exhausted
01:36:59.868Z  fixture_get_returned: affected official scores still null
01:36:59.906Z  GamesViewModel applied the stale resume_get snapshot
```

The process was then force-stopped and relaunched:

```text
01:37:14.832Z  process_started (new process android-1788572234816239)
01:37:15.006Z  initial listener snapshot/model application used persisted stale values
01:37:17.155Z  games listener received finalized values
01:37:17.158Z  GamesViewModel applied finalized values and notified listeners
```

Fresh data therefore arrived approximately 2.32 seconds after process start and 2.14 seconds after the initial stale listener snapshot. The reporter observed the Tips scores change at approximately the same time.

### Boundaries established by this reproduction

| Boundary | Result |
| --- | --- |
| Android lifecycle callback and coordinator gating | Worked: every qualifying return logged a complete resume attempt. |
| Android reconnect helper | Failed: `goOffline()`/`goOnline()` never produced `/.info/connected == true` in the retained process. |
| Explicit fixture `get()` | Completed but returned the old games snapshot while disconnected. |
| Games listener in the retained process | Never delivered the finalized fixtures during the observed failure. |
| `GamesViewModel` snapshot application | Worked: it accurately applied the snapshot it was given, whether stale or fresh. |
| Tips presentation | Worked: widgets accurately rendered null stale values and later the finalized cold-start values. |
| Live/crowd-score reconciliation | Not involved: `liveScoreCount` was zero for the affected fixtures. |
| Android network transition | Did not repair the retained process. |
| New Android process | Recovered: stale disk cache was followed by a fresh listener snapshot within about two seconds. |

### What this confirms—and what it does not

This reproduction confirms that build 708's resume mitigation does not repair the failing process. It also confirms that the failure is upstream of `GamesViewModel` application and widget rendering: no finalized games snapshot reached those layers until process recreation.

The `/AppConfig` probe adds an important qualification. A backend config mutation was followed at the same timestamp by a full UI rebuild, while the games listener remained silent. This suggests that the process was not uniformly incapable of reacting to all RTDB-backed state. However, because the diagnostic build did not record the config snapshot itself or retain native logcat, the next reviewer should treat this as strong correlated evidence rather than direct proof of a healthy shared RTDB transport.

The evidence does **not** yet identify whether the retained fault is:

- a native games query/listener registration that has become stuck;
- broader native RTDB connection state with unusual local/config-event behavior;
- a Dart subscription that remains present but is no longer represented correctly in the native sync tree;
- an authentication, App Check, DNS, or token-refresh condition visible only in native logs; or
- a FlutterFire/native SDK defect matching one of the upstream reports.

It does show that repeatedly calling `goOffline()`/`goOnline()` on the same `FirebaseDatabase` instance, waiting for `/.info/connected`, issuing `get()` on the listened games path, and inducing an Android network transition are not sufficient recovery mechanisms for this captured state.

## Continuous-observer reproduction — 6-7 September 2026

Build 709 added a manually started observer whose lifetime was independent of a resume attempt. On the retained process `android-1788589418149094`, the probe ran continuously from `2026-09-06T18:01:34.124633Z` until `18:13:58.631081Z`. It attached both `/.info/connected` and a new listener at `/Diagnostics/androidResumeProbe` before reporting `connected: false`.

During that twelve-minute window:

- the connection observer never reported `true`;
- the new diagnostic-path listener never delivered even an initial snapshot;
- the existing config and games listeners delivered no snapshots;
- a qualifying resume at `18:09:25Z` made three ten-second reconnect attempts, all of which timed out; and
- the subsequent games `get()` returned the same stale 422-entry cache in 22 ms and reapplied null scores.

The intended REST write to `/Diagnostics/androidResumeProbe` was rejected with `Missing appcheck token`, so this run does **not** prove how the fresh listener would respond to a confirmed backend nonce. Its failure to complete initial synchronization still shows that creating a new listener on the retained primary `FirebaseDatabase` instance did not repair that client. This eliminates listener-only recreation as the next candidate remedy, but it does not distinguish a dead socket from a live socket on which the SDK declines to send work because of authentication, App Check, or other internal connection state.

Installing build 710 recreated the process. At `2026-09-07T03:52:59.523917Z`, the new process first received the persisted 422-entry snapshot and rendered stale games. At `03:53:04.317880Z`, its games listener received the current 426-entry server snapshot and applied all recent final scores. The config listener similarly moved from its persisted probe value to the current value. Build 710 contained only diagnostic retention and chunked-export changes; the reconnect and refresh implementation was byte-identical to build 708. The recovery therefore came from process recreation, not a transport fix.

The precise conclusion is that the retained primary Firebase client failed to synchronize. The trace does not establish whether its underlying socket was dead or whether a higher native state machine prevented authentication/listen work from being sent. Native logcat captured while the fault is active remains the highest-value evidence for that distinction.

## Expected behavior

When the app returns to the foreground, finalized fixture data already present in the backend should replace any older live/interim scores. The Tips page should update without requiring a force quit, regardless of how long the process has been backgrounded.

## Attempt 1: explicit fixture refresh on resume

**Shipped in:** build 700
**Primary commit:** `7572556` — `Refresh fixture data after app resume`

The first fix added a lifecycle coordinator to the root app widget. After a genuine background-to-resumed transition it:

1. Waited 500 ms.
2. Called `DAUCompsViewModel.refreshFixtureDataFromServer()`.
3. Delegated to `GamesViewModel.refreshFromServer()`.
4. Read the configured games path with `DatabaseReference.get()`.
5. Rebuilt the in-memory game list from the returned snapshot and notified listeners.

The coordinator also prevented overlapping refreshes and retried errors classified as transient RTDB disconnects after one and two seconds.

Relevant code:

- `lib/services/app_resume_refresh_coordinator.dart`
- `lib/main.dart`
- `lib/view_models/daucomps_viewmodel.dart`
- `lib/view_models/games_viewmodel.dart`

Tests added for this attempt verified lifecycle gating, retries, single-flight behavior, and that a fixture snapshot containing finalized scores updates the `GamesViewModel`. They did not exercise a native Android Firebase client, Android background suspension, disk persistence, or a stale-to-fresh transition against a real backend.

### Why attempt 1 was insufficient

The physical-device report from build 700 showed that an explicit `get()` did not guarantee a fresh UI in this runtime condition. The Firebase API can fall back to locally cached data when a server value cannot be obtained, so the read alone was not proof that the resumed client had re-established a healthy server connection. The test doubles always returned the supplied snapshot and could not reproduce the suspected native connection/cache state.

An earlier review suggested that `get()` always trusts an attached listener's cache. That should not be treated as established fact: the Android Firebase documentation describes `get()` as attempting the server and falling back to cache if necessary. The unresolved question is what the FlutterFire/native client actually did in this long-background scenario.

## Supporting change: live-score reconciliation

**Primary commits:**

- `c8f6cb7` — `Refresh game cards from live scores`
- `787fff6` — `Fix live score reconciliation after fixture refresh`

The Stats view model maintains live scores separately from the canonical fixture list. A fixture refresh replaces `Game` instances, so supporting work was added to:

- listen for `GamesViewModel` changes;
- reconcile cached live scores onto the current game instances;
- clear live scores that have disappeared; and
- ignore stale live scores when both official fixture scores are present.

Tests verify that live scores update current game cards and that stale live scores do not override a fixture with complete official scores. This work protects the UI once fresh fixture data reaches the in-memory games model; it does not establish that the Android client obtained that fresh fixture data after resume.

## Attempt 2: restart the Android RTDB connection before refreshing

**Shipped in:** build 702
**Primary commit:** `c9a7531` — `fix(android): resync realtime database on resume`

The second fix retained the explicit fixture refresh and inserted an Android-only connection reset before it:

1. Call `FirebaseDatabase.goOffline()`.
2. Call `FirebaseDatabase.goOnline()`.
3. Subscribe to `/.info/connected` and wait until it reports `true`, with a 10-second timeout.
4. Retry the reconnect after one and two seconds if it fails.
5. Continue to the fixture refresh even if all reconnect attempts fail.
6. Run the existing games-path `get()` and apply its snapshot.

The lifecycle coordinator was also tightened so an `inactive` event alone does not count as having entered the background. The intended runtime flow is now:

```text
Android background -> resumed
    -> 500 ms delay
    -> RTDB goOffline/goOnline
    -> wait for /.info/connected == true
    -> read fixtures with get()
    -> replace GamesViewModel games
    -> notify listeners
    -> StatsViewModel reconciles live scores
    -> Tips page rebuilds
```

Relevant code:

- `lib/services/app_resume_data_refresher.dart`
- `lib/services/app_resume_refresh_coordinator.dart`
- `lib/services/configured_realtime_database.dart`
- `lib/main.dart`

Tests added for this attempt verify:

- the reconnect happens before the fixture refresh on Android;
- reconnect is skipped on iOS;
- reconnect retries are bounded;
- reconnect failure does not prevent the fixture refresh;
- `goOffline()` precedes `goOnline()`;
- the helper waits for `/.info/connected == true` and times out otherwise; and
- an `inactive`-only lifecycle sequence does not trigger the refresh.

These tests compile and pass, but they use mocks and controlled streams. They do not prove that native RTDB listeners have resynchronized, that the subsequent fixture read is fresh, or that the Android UI has consumed the new state after a multi-day suspension.

## What the earlier uninstrumented observation suggested

The Tips game card displays the interim-score banner only when crowd-sourced/live scores exist and at least one official fixture score is missing. When both official scores exist, the official values take precedence and stale live scores are ignored by the reconciliation logic.

The symptom suggested that the Android in-memory `Game` still lacked at least one finalized official score after resume. It was less consistent with a simple repaint failure or a stale live-score overlay on top of an otherwise current fixture.

Before instrumentation, force quit only narrowed the fault toward state retained across Android background/resume. At that point the evidence did not distinguish among:

- the expected lifecycle callback never running;
- the coordinator deciding no background transition occurred;
- the registered view model not being ready or not being the instance used by the visible page;
- RTDB reporting connected before the required data was synchronized;
- `get()` returning old persisted data or otherwise not delivering the current server snapshot;
- the fresh snapshot arriving but being dropped or overwritten by a later stale listener event;
- listeners failing to resume or being attached to stale state; or
- the model updating without the visible Tips dependency rebuilding.

The build-708 reproduction has now resolved most of these alternatives for the captured incident: the handler ran; `get()` returned stale values; no fresh games event arrived; the model applied exactly what it received; no rollback occurred; and the widgets rendered the model accurately. The unresolved boundary is inside or immediately below the retained games subscription/native RTDB synchronization state.

## Known gaps after the instrumented reproduction

1. **No native logcat from the failure window.** Native RTDB logging was enabled, but the phone was not attached to ADB. The durable JSON trace therefore lacks native connection, authentication, App Check, DNS, token-refresh, and sync-tree details.
2. **~~The resolved native Android SDK version is not recorded.~~ Resolved.** An earlier revision of this report stated `firebase_database` 12.4.2; that was wrong. Verified against `pubspec.lock` at build-708 commit `0c4bf52` and the resolved plugin sources, build 708 used:

   | Component | Version |
   | --- | --- |
   | `firebase_database` (Dart) | 12.5.0 |
   | `firebase_core` (Dart) | 4.14.0 |
   | Firebase Android BoM | 34.18.0 |
   | `com.google.firebase:firebase-database` (native) | 22.0.1 |

   The BoM is set by `FirebaseSDKVersion=34.18.0` in the `firebase_core` plugin's `android/gradle.properties`, and the project does not override it; the native `firebase-database` version follows from that BoM. The remaining task is to compare these versions against upstream defect reports and release notes, not to determine them.
3. **The config probe is correlated rather than directly traced.** The exact probe timestamp matches an otherwise unexplained full widget rebuild, but build 708 does not record ConfigViewModel snapshots or the probe value.
4. **Games subscription generations are not logged.** The trace shows no games event, but does not identify the native listener registration/generation or prove whether it remained registered below the Dart subscription.
5. **Other long-lived RTDB listeners were not individually traced.** The config result suggests non-uniform behavior, but Tips, Stats, and Tippers stream health was not recorded at the same boundary.
6. **Device conditions remain incomplete.** Exact Pixel model, Android version, battery optimization, background restriction, network type, VPN, and Private DNS settings were not recorded.
7. **The current failure fall-through remains misleading.** After approximately 33 seconds of failed reconnect attempts, the code continues to a cache-capable `get()` and reports the fixture refresh as completed even though no connection was established.
8. **Mocks cannot reproduce this state.** Existing tests establish call order and application behavior, but not native Android process retention, persistence, or listener recovery.
9. **The widget boundary stops being observable for newly built cards once the season ends.** `GameTipViewModel` decides once, in its constructor, whether to subscribe to `GamesViewModel`, and that decision is false for instances constructed after the final round completes. Existing instances keep working; new ones — notably every card in a process created by a cold start, which is how the September stale-to-fresh transition was proved — do not. A widget-level null result then fails to distinguish a broken fix from a subscription that was never created. See *Post-season testing* for the required workaround. This did not affect the September reproduction, which failed upstream of the model.

## Independent read-only audit

An independent agent reviewed the current implementation and history without changing code. Its highest-priority hypothesis is that build 702 may be invoking the same failing native Android reconnect operation rather than repairing it.

Two upstream reports closely resemble the observed pattern:

- [FlutterFire issue #17769: Realtime Database fails to reconnect on Android](https://github.com/firebase/flutterfire/issues/17769)
- [Firebase Android SDK issue #7549: Realtime Database cannot reconnect](https://github.com/firebase/firebase-android-sdk/issues/7549)

Those reports describe Android clients that remain disconnected after backgrounding or an explicit disconnect, where `goOnline()` does not restore `/.info/connected` and an app restart does. They were closed without a demonstrated SDK fix, so they are supporting evidence for a hypothesis, not confirmation that this app has the same defect.

~~The dependency lock currently resolves `firebase_database` 12.4.2.~~ **Corrected:** build 708 resolved `firebase_database` 12.5.0 on native `firebase-database` 22.0.1 via Firebase BoM 34.18.0 — see *Known gaps* item 2 for the verified table. The next investigation should compare that specific native version's behavior with the upstream reports. The official Android [`Query.get()` documentation](https://firebase.google.com/docs/reference/android/com/google/firebase/database/Query#get()) is also important: it describes a server request that may fall back to local cache when the client cannot obtain server data. That behavior fits the masked-failure path above.

Before device telemetry, the audit ranked the hypotheses as follows:

1. Native Android RTDB connection remains stuck; all reconnect waits fail, then the fixture read falls back to stale persisted data.
2. The lifecycle coordinator never sees the required background event, so no resume work runs.
3. The explicit refresh gets current data but a stale listener event subsequently rolls the model back.
4. The model becomes current but the visible game-card/view-model chain does not rebuild from it.

The build-708 reproduction strongly supports hypothesis 1 for this incident. It directly rules out hypothesis 2, found no evidence for hypothesis 3, and rules out hypothesis 4 as the primary cause because the same widgets rendered finalized values as soon as a fresh cold-start snapshot reached the model.

## Relevant older history

This area has had several Android RTDB lifecycle/persistence experiments, including commits `55a21bf`, `4528d3f`, `2eeb0e1`, and `6be3232`. Earlier versions also resubscribed individual view models on lifecycle resume before that observer-based approach was later removed. The next investigator should review those diffs for previously observed failure modes, but should not assume they describe the present bug.

## Second independent read-only analysis (30 August 2026, corrected)

*This section was reviewed by a third party across two rounds after its first version was written. Those reviews found real errors — a flawed proposed test, two overstated citations, an unsupported claim that two hypotheses "collapse" into one, and an incorrect open/closed status for two upstream issues. The text below is corrected accordingly; the retracted claims are kept visible, struck through, rather than silently removed.*

A second agent reviewed the current code (`lib/services/app_resume_refresh_coordinator.dart`, `lib/services/app_resume_data_refresher.dart`, `lib/services/configured_realtime_database.dart`, `lib/main.dart`, `lib/view_models/games_viewmodel.dart`, `lib/view_models/gametip_viewmodel.dart`) without changing it, and searched for upstream reports against `firebase_database`/FlutterFire/the native Android SDK. Its surviving contribution is narrow: one concrete mechanism the existing hypotheses had not named precisely (unconfirmed), and a corrected reading of the upstream issue corpus — which turns out to be thinner corroboration than this section first claimed. It does not change the report's priority ordering or its conclusion that device evidence must come before another fix.

### A more specific version of hypothesis 1: `get()` is called on the same reference that already has a live listener attached

`GamesViewModel` attaches a persistent `.onValue` listener to the games path once, in `_listenToGames()` (`lib/view_models/games_viewmodel.dart:74-81`), when the view model is constructed:

```dart
_gamesStream = _db.child(_gamesPath).onValue.listen((event) {
  _queueGamesSnapshotProcessing(event.snapshot);
});
```

`refreshFromServer()`, which both resume fixes ultimately call, then does:

```dart
Future<void> refreshFromServer() async {
  await _teamsViewModel.initialLoadComplete;
  await _dauCompsViewModel.initialDAUCompLoadComplete;
  await _applyGamesSnapshot(await _db.child(_gamesPath).get());
}
```

`_db.child(_gamesPath)` is the *same location* the long-lived listener is already attached to, and `_db` is the single shared `configuredRealtimeDatabase` instance. Firebase Realtime Database's `get()` is documented to fall back to local cache when it "is unable to return the server value" — but the more specific behavior worth verifying is that when a location already has an active listener, several Firebase engineers and issue threads describe `get()` as short-circuiting to that listener's already-synced value rather than always forcing a fresh round trip, on the theory that an active listener is assumed to be current. Search did not turn up an unambiguous, quotable sentence to that exact effect in the currently published docs (the official pages we could fetch only state the "falls back to cache if the server value can't be obtained" behavior), so **this should be treated as a hypothesis to instrument and confirm, not an established fact** — same evidentiary bar the rest of this report holds itself to.

If true, it means attempt 1 and attempt 2's "explicit fixture refresh" was never actually capable of proving freshness independent of the pre-existing `_gamesStream` listener: it reads through the same subscription.

~~That reframes the open question from "why didn't the explicit `get()` refresh get the server value" to "why didn't the pre-existing listener resync after the native connection reset" — i.e. hypotheses 1 and 2 in the existing audit collapse into a single question about the *listener's* resync, not the explicit read.~~ **Retracted.** A third-party review correctly pointed out this does not follow: "a stuck native connection" (hypothesis 1) and "the lifecycle coordinator never sees the required background event, so no resume work runs at all" (hypothesis 2) remain distinct and independently falsifiable — the second one never reaches `get()` or the listener at all. The `get()`/active-listener mechanism above is at most a refinement of hypothesis 1, not a merger of 1 and 2.

~~**Suggested test:** on resume, in addition to the existing `get()` call, issue a `get()` against a freshly created `DatabaseReference`/`FirebaseDatabase` path with no attached listener...~~ **Retracted — this test was wrong as proposed.** A new `DatabaseReference` object for the same path, obtained from the same `FirebaseDatabase`/`FirebaseApp` instance, is not an independent read: the Dart `DatabaseReference` is a thin locator, and the native SDK keys its sync tree and listener bookkeeping by path within one database instance, not by which Dart object made the call. Constructing another reference to `_gamesPath` off the same `_db` would still be routed through whatever state the existing listener has. A genuinely independent read would require a second `FirebaseApp`/`FirebaseDatabase` instance pointed at the same database URL — an experiment worth weighing against its own complexity and cost, not a free instrumentation add.

### The long-lived `_gamesStream` subscription is never recreated across resume

Both shipped fixes only call `goOffline()`/`goOnline()` on the shared `FirebaseDatabase` instance (`lib/services/configured_realtime_database.dart:44-55`) and then issue one `get()`. They never cancel/recreate `GamesViewModel._gamesStream` itself (contrast with `saveBatchOfGameAttributes()`, which does exactly that around writes). If the native listener object attached at app start is the thing left in a stuck/zombie state after a long background period, a database-level `goOffline()`/`goOnline()` cycle restoring `/.info/connected` does not by itself guarantee that *this specific listener* has resynced. Force-quitting fixes it because a cold start creates a brand-new listener object with no stale state to inherit.

**Proposed experiment (behavioral, not passive instrumentation — flagging that distinction per review feedback):** on resume, cancel and recreate `_gamesStream` before the fixture refresh, and log whether that changes the outcome. This is weak evidence either way on its own: the reporter on flutterfire#2590 (cited below) is reported to have said that cancelling and recreating subscriptions around pause/resume did **not** fix their equivalent failure — that detail comes from a reviewer's reading of the thread and has not been independently verified here — so a negative result would not rule out a stuck-listener mechanism, only this specific mitigation for it. Treat it as one input to the broader device-telemetry investigation the report already calls for, not a standalone diagnostic.

### Upstream evidence: some corroboration, correctly narrower than first stated

The original version of this section cited four upstream issues as equivalent evidence. A third-party review correctly flagged that they are not all the same failure mode; the corrected list:

- [FirebaseExtended/flutterfire#2590 — cannot restore RTDB connection after backgrounding; only a full app kill/restart recovers it](https://github.com/FirebaseExtended/flutterfire/issues/2590) — the strongest match. Same product (Realtime Database), same trigger (backgrounding), same workaround (force restart). **Closed** 2020-05-20 — the same day it was opened, carrying the label `blocked: customer-response`, with no demonstrated fix.
- [firebase-android-sdk#5510 — Realtime Database connection lost on Wi-Fi disconnect/reconnect and does not recover on its own](https://github.com/firebase/firebase-android-sdk/issues/5510) — same product, a related but distinct trigger (network transition rather than backgrounding specifically). **Closed** 2023-11-10, no demonstrated fix.
- ~~[firebase-android-sdk#2970 — Realtime Database repeatedly connects/disconnects every ~2 minutes while backgrounded]~~ **Correction:** on closer reading this issue's root cause was traced to the reporter's own code calling `DatabaseRef.get()` from a periodic ~30-minute `WorkManager` job alongside a long-running foreground service, not a plain background/resume cycle. It shows RTDB connection handling can be fragile under background conditions in general, but it is not a close match to this app's scenario and should not have been presented as equivalent-strength evidence.
- ~~[flutterfire#6355 — Firebase taking too long to reconnect after returning from background]~~ **Correction:** this issue is about **Cloud Firestore**, not Realtime Database — its errors are Firestore/DNS resolution failures (`Unable to resolve host firestore.googleapis.com`), and it is filed under `firebase_core` covering cross-SDK network setup, not the RTDB client. It is at best indirect evidence that Android background/DNS conditions can disrupt long-lived Firebase connections in general; it should not have been cited as if it were an RTDB-specific report.

~~...both still open with no confirmed root-cause fix from Firebase.~~ **Retracted — this was wrong.** A third-party review flagged that #2590 and #5510 are both closed, not open. Verified via the GitHub API, and the correction extends to every upstream issue this report cites, including the two in the original audit above:

```text
flutterfire#2590             closed 2020-05-20   (opened and closed same day)
firebase-android-sdk#5510    closed 2023-11-10
firebase-android-sdk#7549    closed 2025-11-17
flutterfire#17769            closed 2025-11-20
```

**Reading these states correctly matters.** The GitHub API reports `state_reason: completed` for all four, but that is the default for *any* manual close and is not a fix signal — it does not distinguish a resolved defect from a triage or stale-bot close. #2590 is the clearest case: closed the same day it was opened, under `blocked: customer-response`. None of the four carries a linked fix commit or PR, which is consistent with the original audit's own careful wording that #7549 and #17769 "were closed without a demonstrated SDK fix."

The corrected state of the upstream evidence is therefore weaker than either version of this section implied: four closed issues, none with a demonstrated fix, of which only one (#2590) closely matches this app's symptom. That is enough to say the defect class is real and recurring, and enough to say a Dart-level `goOffline()`/`goOnline()` retry loop cannot be assumed to succeed where a near-identical report shows it did not. It is **not** enough to justify another speculative behavioral change. If anything it argues the opposite: the upstream corpus cannot settle this, so the next move must be first-party evidence captured on the affected device.

At the time this section was written, that account still required device evidence. The 4-5 September build-708 reproduction now confirms the observable sequence: the retained process remains SDK-disconnected during the resume attempts, the cache-capable `get()` supplies stale data, and a new process receives a fresh games-listener snapshot. It still does not establish the internal native cause or prove the narrower active-listener short-circuit mechanism proposed above.

## Independent review outcome

The independent review agreed that the next build should remain in diagnosis mode and corrected three overstatements made while interpreting the first trace:

1. The build-708 `/.info/connected` observer ended with each resume pipeline. It was not running when the `/AppConfig` probe was written 99 seconds after attempt 5, so the trace does not prove that the config event occurred while the SDK reported disconnected. The old client retained state that prevented games synchronization, but the evidence does not yet distinguish games-listener state from shared transport state.
2. The post-season `GameTipViewModel` subscription decision is per instance and is made at construction. Existing instances keep listening; instances created after the completion threshold never start listening. This matters most on the cold-start comparison leg.
3. Build 708's resolved versions are `firebase_database` 12.5.0, `firebase_core` 4.14.0, Firebase Android BoM 34.18.0, and native `firebase-database` 22.0.1.

The agreed next experiment is therefore a continuously observed connection state plus backend-written nonces on both an existing listener and a newly attached listener. The trace must also record observer attachment and cancellation so readers can see exactly which time windows contain connection evidence. No further production behavior change should be selected merely from the fact that force stop works. Process recreation resets several layers at once; the smallest failed layer still needs to be identified.

## Diagnostic implementation used in the reproduction

The instrumentation is disabled by default and activates only in an Android build compiled with:

```text
--dart-define=ANDROID_RESUME_DIAGNOSTICS=true
```

The Android CI workflow enables this flag for APK and AAB artifacts built from `testing` and explicitly disables it for builds from `main`. Consequently, the Google Play internal-track build contains the diagnostic recorder and admin export page, while the production build does not.

The diagnostic build retains build 702's reconnect timing, retries, failure fall-through, and fixture refresh behavior. It adds:

- a process identifier and correlated resume-attempt identifier;
- every lifecycle decision made by `AppResumeRefreshCoordinator`;
- a short-lived `/.info/connected` observer attached when the qualifying resume starts, before the existing 500 ms delay;
- the most recent SDK-reported connection value and its age when `goOffline()` is about to run;
- reconnect attempt completion, failure, and final fall-through;
- the explicit fixture `get()` result for games within the recent eight-day window;
- listener snapshots received during and after the attempt, with late events left unattached but timestamped for correlation;
- the applied in-memory game values and `GamesViewModel` notification boundary;
- the score and banner values observed by visible Tips game cards, including throttled unattached observations after the attempt window; and
- native RTDB verbose logging for an attached Android log capture.

Events are serialized in order and appended one record at a time to an on-device JSONL file. The recorder does not re-encode or rewrite the retained buffer for each breadcrumb. On the next process start it removes unreadable or expired records and enforces the 5,000-event safety limit, evicting the oldest non-anomalous records first. Normal events are retained for 14 days; anomalous events and every event belonging to an anomalous attempt are retained for 30 days. Force-quitting does not clear the trace; the next process appends a new `process_started` event after startup pruning.

Admins can open **Android Resume Diagnostics** from the Profile admin options and copy the newline-delimited JSON trace. The panel is absent when the compile-time flag is disabled.

The connection observer is not passive. Attaching any RTDB listener may influence native connection activity, and the pre-reconnect observer is a real behavioral delta from the failing production build. The first capture question is therefore **"does the stale-data problem still reproduce with diagnostics enabled?"** The trace explicitly records `connection_observer_attached`, and its values are named `sdk_reported_connection_state`; they represent the SDK's local belief, not independent proof that the socket or data listeners are healthy. If the problem does not reproduce, that run cannot be treated as evidence that the production issue is fixed.

No conditional reconnect, listener recreation, second Firebase app, retry change, or other proposed mitigation is included in this diagnostic change.

### Build-709 diagnostic experiment

The build-709 candidate extends the recorder without changing recovery behavior:

- every resume-attempt connection observer records its generation, attachment, cancellation request, successful cancellation, error, and unexpected completion;
- every games listener records a generation across attachment, snapshot receipt, model application, error, completion, cancellation request, and successful cancellation;
- the existing `/AppConfig` listener records only whether `resumeProbe` is present and its value, avoiding unrelated config values;
- the diagnostics page can manually attach an extended `/.info/connected` observer and a fresh listener at `/Diagnostics/androidResumeProbe`;
- both extended subscriptions share a probe identifier and generation, and record their complete attachment/cancellation lifetime; and
- the client never writes either probe value. Both nonces must be written externally from the backend or Firebase console.

The extended probe is deliberately manual. Do not start it before the long background interval: adding listeners could influence RTDB connection activity and suppress the fault being investigated. Use this sequence:

1. Leave the diagnostic build in the background long enough to reproduce the stale-data state.
2. Resume and confirm that the games UI is stale. Do not force-stop the app.
3. Open **Android Resume Diagnostics**, copy the trace as a before-state, and press **Start probe**.
4. From the backend, write a unique **bare string or number** nonce to `/Diagnostics/androidResumeProbe`. Do not write a map or list: the recorder deliberately replaces structured probe values with their type name to keep the trace bounded.
5. Write a different unique bare string or number nonce to `/AppConfig/resumeProbe`.
6. If the selected competition is a dedicated test competition, change a known test fixture's official score to a unique test value. Do not mutate a canonical production or historical fixture. The games-listener trace records the received score and generation.
7. Wait at least one minute without triggering another resume pipeline, reload the diagnostics page, press **Stop probe**, and copy the complete trace.
8. Only after the trace is safely copied should the process be force-stopped for the cold-start comparison.

Interpret the simultaneous probe window as follows:

| Extended connection state | Fresh diagnostic listener | Existing config listener | Existing games listener | Interpretation |
| --- | --- | --- | --- | --- |
| `false` throughout | no nonce | no nonce | no update | Supports a shared retained transport/client failure. |
| `false` throughout | receives backend nonce | no backend nonce | no update | The connection indicator is contradicted by confirmed server delivery. New work succeeds while existing registrations remain stale. |
| `false` throughout | receives backend nonce | receives backend nonce | no update | The connection indicator is contradicted by confirmed server delivery; the existing config registration is alive and the games registration is specifically stale. |
| `false` throughout | receives backend nonce | receives backend nonce | receives test score and UI updates | The connection indicator is contradicted by confirmed server delivery and cannot be used as the recovery gate in this state. |
| `true` or transitions to `true` | receives nonce | receives nonce | no update | Supports a games-listener or games-query registration failure. |
| `true` or transitions to `true` | receives nonce | no nonce | no update | Supports multiple stale existing registrations rather than a failure to create new work. |
| `true` or transitions to `true` | receives nonce | receives nonce | receives new snapshot, UI remains stale | Moves the fault above RTDB into model/view-model/widget propagation. |
| `true` or transitions to `true` | receives nonce | receives nonce | receives test score and UI updates | Starting the extended probe coincided with full client recovery; the diagnostic listener attachment may itself have repaired the retained state. |
| any | listener error | any | any | Interpret the recorded error first; verify rules, authentication, and App Check before drawing a transport conclusion. |

A fresh listener may itself prompt RTDB to reconnect. If the connection observer changes to `true` immediately after the fresh listener attaches, that is evidence from the experiment, not proof that the pre-probe client was healthy. The observer lifetime and generation fields are required when interpreting every nonce timestamp.

### Next diagnostic candidate: independent Firebase client

The build-709 result rules out recreating a listener on the retained primary client, while repeated `goOffline()`/`goOnline()` cycles have already failed. Before attempting the much larger change needed to replace the application's database references and view-model graph, the next diagnostic build creates a second named `FirebaseApp` only when an admin presses **Start secondary client**.

The secondary client:

- uses the same Firebase options and RTDB URL but a unique app name;
- activates App Check independently (Play Integrity in release builds) and records forced-token readiness without recording the token;
- creates its own `FirebaseDatabase` with persistence disabled;
- attaches independent listeners for `/.info/connected`, `/Diagnostics/androidResumeProbe`, `/AppConfig/resumeProbe`, and the selected competition's games path;
- logs bounded recent-game scores, listener errors, and complete observer/client lifetimes; and
- never replaces the primary database, refreshes application models, writes backend data, or changes the visible Tips UI.

Run it only after the stale condition is visible and the primary extended probe is running. Capture native RTDB logcat before starting the secondary client, since creating it is a behavioral experiment that may add authentication and network activity. Then start the secondary client, wait for its initial snapshots, and write scalar backend nonces where App Check-authorized tooling permits.

Because persistence is disabled before any reference is created, the secondary client starts with no RTDB data cache. Any snapshot it delivers for the diagnostic, config, or games data paths therefore came through that secondary client's server synchronization rather than persisted local data. `/.info/connected` is different: it remains SDK-generated connection metadata and is not itself a server data snapshot.

Two operational preconditions are mandatory before committing to another long-background cycle:

1. **Healthy control:** immediately after installing the candidate, start the primary probe and then the secondary client while the app is healthy. Confirm `tokenReady: true`, secondary `connected: true`, and initial snapshots from the diagnostic, config, and games observers. Stop the secondary client before stopping the primary probe, and export the trace. Do not begin the long-background run if this control fails.
2. **Authorized nonce write:** verify a scalar write to `/Diagnostics/androidResumeProbe` before backgrounding the app. `scripts/set_android_resume_probe_nonce.sh` uses the authenticated Firebase CLI against only that diagnostic path and reads the value back. It contains no credential; the operator must already be logged into the project. The REST call used in build 709 is not an acceptable substitute because App Check rejected it.

The nonce path was validated on 7 September 2026: the script successfully wrote and read back the scalar `control-20260907-secondary-client`. Leave that value in place for the healthy control's initial-snapshot check, then use a new unique scalar for the stale-client experiment.

Interpretation:

| Primary client | Secondary client | Interpretation |
| --- | --- | --- |
| remains disconnected/stale | obtains App Check token, connects, and receives current snapshots | The failure is scoped above process networking and below the application graph. A complete fix could rebuild or indirect every captured database reference. A smaller partial mitigation could use the fresh client for a one-shot recovery read and apply that snapshot to `GamesViewModel`, while accepting that primary live listeners remain wedged until cold start. |
| remains disconnected/stale | App Check activation or token refresh fails | Investigate Play Integrity/App Check before changing RTDB reference ownership. |
| remains disconnected/stale | token succeeds but connection/listeners remain silent | The fault may be process/network-stack-wide or shared below the Firebase app instance; recreating Dart/native database objects is not justified. |
| recovers when secondary client starts | secondary also connects | Starting independent Firebase activity may have repaired shared lower-level state. Repeat before selecting a fix and correlate native logs. |
| any | explicit listener error | Interpret the recorded error first; do not infer transport state from silence. |

The one-shot recovery read is deliberately not part of this diagnostic candidate. If the secondary client succeeds, it becomes a lower-blast-radius option for correcting the stale fixture UI while the larger reference-ownership redesign is evaluated. It would not restore ongoing config, tips, stats, or games streaming and must not be described as full client recovery.

## Post-season testing: what still works, and one gate that breaks the UI boundary

The 2026 comp closes on 6 September 2026. Organic fixture-score changes stop at that point. **This does not close the testing window for this defect**, but it does invalidate one boundary unless deliberately worked around.

### The reproduction does not require live season data

The failure needs only three things, none of them season-dependent:

1. a long background interval on a physical Android device;
2. a server-side write to a path the client is listening to; and
3. the client failing to observe that write.

A write made from the Firebase console or the app's admin screens is indistinguishable, from the RTDB client's perspective, from one made by the fixture update service. The games-path failure itself — not merely the `/AppConfig` probe — therefore remains fully reproducible after the season ends.

**Write to a dedicated test node or test competition, not to canonical scores.** Historical fixture values feed stats, ladders, and leaderboards, and returning clients still read them after the season. A test comp isolates the experiment from that blast radius and, per the gate discussion below, is needed anyway to keep the widget boundary observable. Being the only active client is an advantage: no interference and no user-visible risk. Backend deploys are also unblocked once the comp closes, so any experiment needing a function change becomes cheaper rather than harder.

### The gate that breaks post-season UI verification

`GameTipViewModel` decides once, in its constructor, whether to observe `GamesViewModel` at all (`lib/view_models/gametip_viewmodel.dart:112-114`):

```dart
_listensToGamesViewModel =
    _currentDAUComp.latestsCompletedRoundNumber() <
    _currentDAUComp.daurounds.length;
```

`latestsCompletedRoundNumber()` (`packages/dau_shared/lib/models/daucomp.dart:56-72`) returns the highest round number whose last kickoff is more than six hours in the past. Once the final round clears that window it equals `daurounds.length` and the comparison becomes false.

**The decision is per-instance and made once, at construction.** An earlier revision of this section claimed that every `GameTipViewModel` "stops subscribing" six hours after the final kickoff. That was wrong, and the correction matters for how the next test is designed:

- instances constructed *before* the threshold keep their games subscription for their whole lifetime, and continue to update normally;
- instances constructed *after* it never subscribe at all.

So the failure is not a moment when live cards go dark. It is a property of newly built cards — which means **it bites hardest on the cold-start leg of the comparison**, the exact leg this investigation depends on. In the September reproduction, the force-stop relaunch is what proved fresh data reaching the widgets; run that same relaunch after the season ends and every `GameTipViewModel` in the new process is constructed past the threshold, so an unchanged card would prove nothing.

`TipsViewModel` does still observe `GamesViewModel` (`lib/view_models/tips_viewmodel.dart:73,90`), and `GameTipViewModel` observes `TipsViewModel`, so a rebuild can still be triggered indirectly. That path is not a substitute: `_tipsUpdated` refreshes `_tip` and then calls `_syncTipGameScoring()`, which assigns the card's *existing* `game.scoring` onto the tip. Only `_gamesViewModelUpdated` — the gated path — replaces the `Game` the card renders from. An indirect notification can therefore repaint a card without changing the scores it shows.

**Consequence:** a post-season widget-boundary null result does not distinguish a broken fix from a subscription that was never created. The acceptance criterion "resuming updates the Tips page" is unsatisfiable as written for any card built after the threshold.

This gate is not implicated as the cause of the September reproduction — that failure was established at the RTDB layer, upstream of the model, with the games listener silent and the last observed `/.info/connected` reading false. It is a separate hazard affecting testing conducted after the season ends.

### Required workaround

Either of the following restores a valid test, in order of preference:

1. **Create a test competition whose rounds extend past the current date.** This keeps the gate open and preserves full end-to-end verification, including the widget boundary and the acceptance criteria below unchanged. Preferred, since it costs one admin-created comp and restores the complete signal.
2. **Verify at the model boundary instead of the UI.** The diagnostic trace records `games_listener_snapshot_received` and `games_model_applied` independently of any widget, which is sufficient to diagnose the RTDB fault. The September reproduction already established that the model-to-widget path renders correctly once fresh data reaches it, so this is a sound substitute for diagnosis — but it does not exercise the presentation boundary, so it cannot on its own satisfy the acceptance criteria.

Whichever is chosen must be stated explicitly in the next reproduction record, because a widget-boundary null result means something entirely different before and after the season ends.

## Acceptance criteria for a future fix

A future change should not be promoted solely because mocked tests pass. It should demonstrate all of the following:

- a physical Android client can remain backgrounded while a fixture changes from interim to finalized;
- resuming updates the Tips page to both finalized official scores without force quit;
- logs show which server/listener/model/UI events produced the update;
- the behavior is repeatable after a long background interval or a validated equivalent Android suspension scenario;
- iOS behavior remains unchanged; and
- automated coverage protects the specific failure point identified by the investigation.

**Post-season qualification.** The second criterion depends on `GameTipViewModel` observing `GamesViewModel`, which is disabled once the final round has completed (see the preceding section). After 6 September 2026 this criterion can only be satisfied against a competition with rounds extending past the current date. Substituting a model-boundary check does not satisfy it, and a fix must not be promoted on model-boundary evidence alone — the widget boundary is where two of the four original hypotheses lived.

Until that evidence exists, the issue should be treated as open and the current reconnect logic as an unsuccessful mitigation rather than a verified fix.
