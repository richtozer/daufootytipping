import {onSchedule} from "firebase-functions/v2/scheduler";
import {resolveLocalDartFunctionUrl} from "./local_emulator_functions";

export interface ScheduledFixtureDownloadLoggerLike {
  log(message: string): void;
  warn(message: string): void;
  error(message: string): void;
}

export interface ScheduledFixtureDownloadDependencies {
  fetchImpl?: typeof fetch;
  commandUrl?: string;
  commandSecret?: string;
  logger?: ScheduledFixtureDownloadLoggerLike;
  environment?: Record<string, string | undefined>;
}

const COMMAND_URL_ENV_KEY = "DART_FIXTURE_DOWNLOAD_COMMAND_URL";
const COMMAND_SECRET_ENV_KEY = "BACKEND_SCORING_COMMAND_SECRET";

const FIXTURE_DOWNLOAD_COMMAND_SECRET_HEADER = "x-backend-scoring-secret";
const FIXTURE_DOWNLOAD_SCHEDULE = "0 16 * * *";

/**
 * Reads one environment value, treating an empty one as absent.
 *
 * @param {string} key Environment variable name.
 * @param {Record<string, string|undefined>} environment Environment to inspect.
 * @return {string|undefined} The value, if it is set and not empty.
 */
function resolveScheduledFixtureDownloadEnv(
  key: string,
  environment: Record<string, string | undefined>,
): string | undefined {
  const value = environment[key];
  return value != null && value.length > 0 ? value : undefined;
}

/**
 * Forwards a scheduled invocation to the Dart fixture-download endpoint.
 *
 * @param {ScheduledFixtureDownloadDependencies} deps Injectable dependencies.
 */
export async function forwardScheduledFixtureDownload(
  deps: ScheduledFixtureDownloadDependencies = {},
): Promise<void> {
  const logger = deps.logger ?? console;
  const environment = deps.environment ?? process.env;
  const commandUrl =
    deps.commandUrl ??
    // Mirrors scheduledFixtureDownloadEndpoint in
    // packages/dau_shared/lib/constants/function_endpoints.dart - keep in sync.
    resolveLocalDartFunctionUrl("scheduled-fixture-download", environment) ??
    resolveScheduledFixtureDownloadEnv(
      COMMAND_URL_ENV_KEY,
      environment,
    );
  const commandSecret =
    deps.commandSecret ??
    resolveScheduledFixtureDownloadEnv(
      COMMAND_SECRET_ENV_KEY,
      environment,
    );

  if (commandUrl == null || commandUrl.length === 0) {
    throw new Error("Scheduled fixture download URL is not configured");
  }
  if (commandSecret == null || commandSecret.length === 0) {
    throw new Error("Scheduled fixture download secret is not configured");
  }

  const fetchImpl = deps.fetchImpl ?? fetch;
  logger.log(`forwardScheduledFixtureDownload: POST ${commandUrl}`);
  const response = await fetchImpl(commandUrl, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      [FIXTURE_DOWNLOAD_COMMAND_SECRET_HEADER]: commandSecret,
    },
    body: JSON.stringify({}),
  });

  if (!response.ok) {
    const responseBody = await response.text();
    throw new Error(
      `Scheduled fixture download failed with HTTP ${response.status}: ` +
        responseBody,
    );
  }

  logger.log("forwardScheduledFixtureDownload: completed successfully");
}

export const scheduledFixtureDownload = onSchedule(
  {
    schedule: FIXTURE_DOWNLOAD_SCHEDULE,
    timeZone: "UTC",
  },
  async () => {
    await forwardScheduledFixtureDownload();
  },
);
