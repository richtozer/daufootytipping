import * as functions from "firebase-functions/v1";
import {resolveLocalDartFunctionUrl} from "./local_emulator_functions";

export type BackendScoringCommandType =
  | "tipWritten"
  | "officialScoreWritten"
  | "liveScoreWritten"
  | "liveScoreHistoryWritten";

export interface BackendScoringCommandPayload {
  commandType: BackendScoringCommandType;
  compKey: string;
  tipperId?: string;
  gameKey?: string;
  sourceEventId: string;
  sourcePath: string;
  scopeKey: string;
  commandId: string;
}

export interface TipWriteSnapshotLike {
  exists(): boolean;
  val(): unknown;
}

export interface TipWriteChangeLike {
  before: TipWriteSnapshotLike;
  after: TipWriteSnapshotLike;
}

export interface TipWriteContextLike {
  eventId: string;
  params: Record<string, string | undefined>;
}

export interface BackendScoringFetchResponseLike {
  ok: boolean;
  status: number;
  text(): Promise<string>;
}

export type BackendScoringFetchLike = (
  url: string,
  init: {
    method: "POST";
    headers: Record<string, string>;
    body: string;
  },
) => Promise<BackendScoringFetchResponseLike>;

export interface BackendScoringCommandLoggerLike {
  log(message: string): void;
  warn(message: string): void;
  error(message: string): void;
}

export interface TipWrittenBackendScoringDependencies {
  fetchImpl?: BackendScoringFetchLike;
  commandUrl?: string;
  commandSecret?: string;
  logger?: BackendScoringCommandLoggerLike;
  environment?: Record<string, string | undefined>;
}

/** The path parameters a scoring command is built from. */
export interface BackendScoringParams {
  compKey: string;
  gameKey: string;
  tipperId?: string;
}

/** What one scoring trigger watches, and which writes to it need a command. */
interface ScoringTrigger {
  /** The data the command is about. `{name}` is a path parameter. */
  sourcePath: string;
  /** The path the trigger watches, when it is deeper than `sourcePath`. */
  triggerPath?: string;
  shouldDispatch(change: TipWriteChangeLike): boolean;
}

const COMMAND_URL_ENV_KEY = "BACKEND_SCORING_COMMAND_URL";
const COMMAND_SECRET_ENV_KEY = "BACKEND_SCORING_COMMAND_SECRET";

/** The header carrying the shared secret to the Dart worker. */
export const BACKEND_SCORING_COMMAND_SECRET_HEADER = "x-backend-scoring-secret";
const LIVE_SCORE_PATH =
  "/Stats/{compKey}/live_scores_backend_v1/{gameKey}";
const PATH_PARAM = /\{(\w+)\}/g;

const SCORING_TRIGGERS: Record<BackendScoringCommandType, ScoringTrigger> = {
  tipWritten: {
    sourcePath: "/AllTips/{compKey}/{tipperId}/{gameKey}",
    shouldDispatch: (change) => !isNoopWrite(change),
  },
  officialScoreWritten: {
    sourcePath: "/DAUCompsGames/{compKey}/{gameKey}",
    shouldDispatch: isOfficialScoreWrite,
  },
  liveScoreWritten: {
    sourcePath: `${LIVE_SCORE_PATH}/current`,
    shouldDispatch: isLiveScoreMaterialWrite,
  },
  // Writing `current` does not touch `history`, so the aggregation this
  // triggers cannot trigger itself.
  liveScoreHistoryWritten: {
    sourcePath: `${LIVE_SCORE_PATH}/history`,
    triggerPath: `${LIVE_SCORE_PATH}/history/{entryKey}`,
    shouldDispatch: (change) => !isNoopWrite(change),
  },
};

// Retries redeliver an event the worker failed (5xx, 429, network). The worker
// is safe to replay: a completed command is skipped. The timeout matches the
// worker's, so a slow run is not abandoned and retried while still running.
const backendScoringDatabase = functions
  .runWith({failurePolicy: true, timeoutSeconds: 300})
  .region("asia-southeast1")
  .database;

/**
 * Deploys the trigger that raises [commandType] commands.
 *
 * @param {BackendScoringCommandType} commandType The command it raises.
 * @return {functions.CloudFunction} The RTDB onWrite trigger.
 */
function scoringTrigger(commandType: BackendScoringCommandType) {
  const {sourcePath, triggerPath} = SCORING_TRIGGERS[commandType];
  return backendScoringDatabase.ref(triggerPath ?? sourcePath).onWrite(
    async (change, context) => {
      await handleBackendScoringWrite(commandType, change, {
        eventId: context.eventId,
        params: context.params,
      });
    },
  );
}

export const tipWrittenBackendScoring = scoringTrigger("tipWritten");
export const officialScoreWrittenBackendScoring =
  scoringTrigger("officialScoreWritten");
export const liveScoreWrittenBackendScoring =
  scoringTrigger("liveScoreWritten");
export const liveScoreHistoryWrittenBackendScoring =
  scoringTrigger("liveScoreHistoryWritten");

/**
 * Builds the command the Dart worker runs for a write to one trigger's path.
 *
 * @param {BackendScoringCommandType} commandType Which trigger fired.
 * @param {BackendScoringParams} params The path parameters of the write.
 * @param {string} sourceEventId Firebase event id, for idempotency.
 * @return {BackendScoringCommandPayload} The command to post.
 */
export function buildBackendScoringCommand(
  commandType: BackendScoringCommandType,
  params: BackendScoringParams,
  sourceEventId: string,
): BackendScoringCommandPayload {
  const {compKey, gameKey, tipperId} = params;
  const values: Record<string, string | undefined> = {...params};
  return {
    commandType,
    compKey,
    ...(tipperId == null ? {} : {tipperId}),
    gameKey,
    sourceEventId,
    sourcePath: SCORING_TRIGGERS[commandType].sourcePath
      .replace(PATH_PARAM, (_, key: string) => values[key] ?? ""),
    scopeKey: `comp:${compKey}/game:${gameKey}` +
      (tipperId == null ? "" : `/tipper:${tipperId}`),
    commandId: buildBackendScoringCommandId(sourceEventId),
  };
}

export function buildBackendScoringCommandId(sourceEventId: string): string {
  return `event_${Buffer.from(sourceEventId, "utf8").toString("base64url")}`;
}

/**
 * Posts the command for a write to one trigger's path, unless the write
 * changes nothing that scoring reads.
 *
 * @param {BackendScoringCommandType} commandType Which trigger fired.
 * @param {TipWriteChangeLike} change RTDB before/after snapshot pair.
 * @param {TipWriteContextLike} context RTDB event context.
 * @param {TipWrittenBackendScoringDependencies} deps Injectable test deps.
 * @return {Promise<void>} Resolves once the command is posted or skipped.
 */
export async function handleBackendScoringWrite(
  commandType: BackendScoringCommandType,
  change: TipWriteChangeLike,
  context: TipWriteContextLike,
  deps: TipWrittenBackendScoringDependencies = {},
): Promise<void> {
  const logger = deps.logger ?? functions.logger;
  const trigger = SCORING_TRIGGERS[commandType];
  if (!trigger.shouldDispatch(change)) {
    return;
  }

  const params = requiredPathParams(trigger.sourcePath, context, logger);
  if (params == null) {
    return;
  }

  await dispatchBackendScoringCommand(
    buildBackendScoringCommand(commandType, params, context.eventId),
    deps,
  );
}

/**
 * Reads the path parameters [sourcePath] names from the event, logging each
 * one that is missing.
 *
 * @param {string} sourcePath The trigger's source path template.
 * @param {TipWriteContextLike} context RTDB event context.
 * @param {BackendScoringCommandLoggerLike} logger Where to report a gap.
 * @return {BackendScoringParams|null} The parameters, or null if one is absent.
 */
function requiredPathParams(
  sourcePath: string,
  context: TipWriteContextLike,
  logger: BackendScoringCommandLoggerLike,
): BackendScoringParams | null {
  const missing = [...sourcePath.matchAll(PATH_PARAM)]
    .map(([, key]) => key)
    .filter((key) => (context.params[key] ?? "").trim().length === 0);
  for (const key of missing) {
    logger.error(`backendScoring command: missing context param ${key}`);
  }
  if (missing.length > 0) {
    return null;
  }

  return {
    compKey: context.params.compKey ?? "",
    gameKey: context.params.gameKey ?? "",
    tipperId: context.params.tipperId,
  };
}

function isNoopWrite(change: TipWriteChangeLike): boolean {
  const beforeExists = change.before.exists();
  const afterExists = change.after.exists();
  if (!beforeExists || !afterExists) {
    return false;
  }

  return stringifySnapshot(change.before.val()) ===
    stringifySnapshot(change.after.val());
}

function isLiveScoreMaterialWrite(change: TipWriteChangeLike): boolean {
  const beforeMaterial = extractLiveScoreMaterial(change.before.val());
  const afterMaterial = extractLiveScoreMaterial(change.after.val());
  const beforeHasScore = hasLiveScoreMaterial(beforeMaterial);
  const afterHasScore = hasLiveScoreMaterial(afterMaterial);

  if (!change.before.exists() || !change.after.exists()) {
    return beforeHasScore || afterHasScore;
  }

  if (!beforeHasScore && !afterHasScore) {
    return false;
  }

  return beforeMaterial.homeInterimScore !== afterMaterial.homeInterimScore ||
    beforeMaterial.awayInterimScore !== afterMaterial.awayInterimScore ||
    beforeMaterial.gameComplete !== afterMaterial.gameComplete;
}

function extractLiveScoreMaterial(
  value: unknown,
): {
  homeInterimScore: string | null;
  awayInterimScore: string | null;
  gameComplete: boolean | null;
} {
  if (value == null || typeof value !== "object") {
    return {
      homeInterimScore: null,
      awayInterimScore: null,
      gameComplete: null,
    };
  }

  const raw = value as Record<string, unknown>;
  return {
    homeInterimScore: normalizeLiveScoreValue(raw.homeInterimScore),
    awayInterimScore: normalizeLiveScoreValue(raw.awayInterimScore),
    gameComplete: typeof raw.gameComplete === "boolean" ?
      raw.gameComplete :
      null,
  };
}

function hasLiveScoreMaterial(
  material: {
    homeInterimScore: string | null;
    awayInterimScore: string | null;
    gameComplete: boolean | null;
  },
): boolean {
  return material.homeInterimScore != null ||
    material.awayInterimScore != null ||
    material.gameComplete != null;
}

function normalizeLiveScoreValue(value: unknown): string | null {
  if (typeof value === "number" && Number.isFinite(value)) {
    return value.toString();
  }
  if (typeof value === "string" && value.trim().length > 0) {
    const numericValue = Number(value);
    return Number.isFinite(numericValue) ? numericValue.toString() : value;
  }
  return null;
}

function isOfficialScoreWrite(change: TipWriteChangeLike): boolean {
  const beforeScores = extractOfficialScores(change.before.val());
  const afterScores = extractOfficialScores(change.after.val());

  if (!change.before.exists() || !change.after.exists()) {
    return afterScores.homeTeamScore != null ||
      afterScores.awayTeamScore != null;
  }

  return beforeScores.homeTeamScore !== afterScores.homeTeamScore ||
    beforeScores.awayTeamScore !== afterScores.awayTeamScore;
}

function extractOfficialScores(
  value: unknown,
): {homeTeamScore: unknown; awayTeamScore: unknown} {
  if (value == null || typeof value !== "object") {
    return {homeTeamScore: null, awayTeamScore: null};
  }

  const raw = value as Record<string, unknown>;
  const current = raw.current != null && typeof raw.current === "object" ?
    raw.current as Record<string, unknown> :
    raw;
  return {
    homeTeamScore: current.HomeTeamScore ?? current.homeTeamScore ?? null,
    awayTeamScore: current.AwayTeamScore ?? current.awayTeamScore ?? null,
  };
}

async function dispatchBackendScoringCommand(
  command: BackendScoringCommandPayload,
  deps: TipWrittenBackendScoringDependencies,
): Promise<void> {
  const logger = deps.logger ?? functions.logger;
  const environment = deps.environment ?? process.env;
  const commandUrl = resolveBackendScoringCommandUrl(
    deps.commandUrl,
    environment,
  );
  if (commandUrl == null) {
    logger.error(
      "backendScoring command: missing command URL configuration",
    );
    return;
  }

  const commandSecret =
    deps.commandSecret ?? resolveBackendScoringCommandSecret(environment);
  if (commandSecret == null) {
    logger.error(
      "backendScoring command: missing command secret configuration",
    );
    return;
  }

  const fetchImpl = deps.fetchImpl ?? globalThis.fetch?.bind(globalThis);
  if (fetchImpl == null) {
    logger.error("backendScoring command: fetch is not available");
    return;
  }

  const response = await fetchImpl(commandUrl, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      [BACKEND_SCORING_COMMAND_SECRET_HEADER]: commandSecret,
    },
    body: JSON.stringify({
      command,
    }),
  });

  const responseText = await response.text().catch(() => "");
  if (response.ok) {
    // The worker skips a command another run has claimed and not finished. If
    // that run died, this event is its only retry, so it must not end here.
    if (isInProgressSkip(responseText)) {
      throw new Error(
        `backendScoring command ${command.commandId} still in progress`,
      );
    }
    return;
  }

  const message =
    `backendScoring command: worker responded with ${response.status}: ` +
    responseText;

  // 429: the worker is at its instance limit, so a retry can succeed.
  if (response.status >= 500 || response.status === 429) {
    throw new Error(message);
  }

  logger.warn(message);
}

/**
 * Whether the worker skipped the command because a run of it is in progress.
 *
 * @param {string} responseText The worker's response body.
 * @return {boolean} True for a skip of a started, unfinished command.
 */
function isInProgressSkip(responseText: string): boolean {
  try {
    const result = JSON.parse(responseText) as Record<string, unknown> | null;
    return result?.skipped === true && result.status === "started";
  } catch {
    return false;
  }
}

export function resolveBackendScoringCommandUrl(
  overrideUrl?: string,
  environment: Record<string, string | undefined> = process.env,
): string | null {
  if (overrideUrl != null && overrideUrl.trim().length > 0) {
    return overrideUrl.trim();
  }

  // Deployed Dart endpoint id. Mirrors backendScoringCommandEndpoint in
  // packages/dau_shared/lib/constants/function_endpoints.dart - TypeScript
  // cannot import it, so keep these in sync by hand.
  const localEmulatorUrl = resolveLocalDartFunctionUrl(
    "backend-scoring-command",
    environment,
  );
  if (localEmulatorUrl != null) {
    return localEmulatorUrl;
  }

  return trimmedOrNull(environment[COMMAND_URL_ENV_KEY]);
}

function stringifySnapshot(value: unknown): string {
  if (value == null) {
    return "";
  }

  return JSON.stringify(value);
}

/**
 * Reads the secret shared with the Dart worker and the fixture download.
 *
 * @param {Record<string, string|undefined>} environment Environment to read.
 * @return {string|null} The secret, or null when it is not set.
 */
export function resolveBackendScoringCommandSecret(
  environment: Record<string, string | undefined> = process.env,
): string | null {
  const value = environment[COMMAND_SECRET_ENV_KEY];
  return value != null && value.length > 0 ? value : null;
}

function trimmedOrNull(value: string | undefined): string | null {
  return value != null && value.trim().length > 0 ? value.trim() : null;
}
