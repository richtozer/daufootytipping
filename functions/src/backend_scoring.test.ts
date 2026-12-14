import {strict as assert} from "node:assert";
import {test} from "node:test";
import {
  BackendScoringFetchLike,
  BackendScoringCommandLoggerLike,
  BackendScoringFetchResponseLike,
  BackendScoringCommandPayload,
  TipWriteChangeLike,
  TipWriteSnapshotLike,
  buildBackendScoringCommand,
  buildBackendScoringCommandId,
  handleBackendScoringWrite,
  liveScoreHistoryWrittenBackendScoring,
  liveScoreWrittenBackendScoring,
  officialScoreWrittenBackendScoring,
  resolveBackendScoringCommandUrl,
  tipWrittenBackendScoring,
} from "./backend_scoring";

class FakeSnapshot implements TipWriteSnapshotLike {
  constructor(
    private readonly existsValue: boolean,
    private readonly value: unknown,
  ) {}

  exists(): boolean {
    return this.existsValue;
  }

  val(): unknown {
    return this.value;
  }
}

class FakeLogger implements BackendScoringCommandLoggerLike {
  public readonly logs: string[] = [];
  public readonly warns: string[] = [];
  public readonly errors: string[] = [];

  log(message: string): void {
    this.logs.push(message);
  }

  warn(message: string): void {
    this.warns.push(message);
  }

  error(message: string): void {
    this.errors.push(message);
  }
}

function createChange(
  beforeValue: unknown,
  afterValue: unknown,
): TipWriteChangeLike {
  return {
    before: new FakeSnapshot(beforeValue != null, beforeValue),
    after: new FakeSnapshot(afterValue != null, afterValue),
  };
}

test("tipWritten: build constructs the expected payload", () => {
  const command = buildBackendScoringCommand(
    "tipWritten",
    {compKey: "comp2026", tipperId: "tipper-1", gameKey: "nrl-01-001"},
    "mFbon+KFfeNZAx38IYGNz1uL6fk=",
  );

  assert.deepEqual(command, {
    commandType: "tipWritten",
    compKey: "comp2026",
    tipperId: "tipper-1",
    gameKey: "nrl-01-001",
    sourceEventId: "mFbon+KFfeNZAx38IYGNz1uL6fk=",
    sourcePath: "/AllTips/comp2026/tipper-1/nrl-01-001",
    scopeKey: "comp:comp2026/game:nrl-01-001/tipper:tipper-1",
    commandId: "event_bUZib24rS0ZmZU5aQXgzOElZR056MXVMNmZrPQ",
  });
});

test("officialScoreWritten: build constructs the expected payload", () => {
  const command = buildBackendScoringCommand(
    "officialScoreWritten",
    {compKey: "comp2026", gameKey: "nrl-01-001"},
    "event-456",
  );

  assert.deepEqual(command, {
    commandType: "officialScoreWritten",
    compKey: "comp2026",
    gameKey: "nrl-01-001",
    sourceEventId: "event-456",
    sourcePath: "/DAUCompsGames/comp2026/nrl-01-001",
    scopeKey: "comp:comp2026/game:nrl-01-001",
    commandId: "event_ZXZlbnQtNDU2",
  });
});

test("liveScoreWritten: build constructs the expected payload", () => {
  const command = buildBackendScoringCommand(
    "liveScoreWritten",
    {compKey: "comp2026", gameKey: "nrl-01-001"},
    "event-789",
  );

  assert.deepEqual(command, {
    commandType: "liveScoreWritten",
    compKey: "comp2026",
    gameKey: "nrl-01-001",
    sourceEventId: "event-789",
    sourcePath: "/Stats/comp2026/live_scores_backend_v1/nrl-01-001/current",
    scopeKey: "comp:comp2026/game:nrl-01-001",
    commandId: "event_ZXZlbnQtNzg5",
  });
});

test("buildBackendScoringCommandId encodes unsafe RTDB key characters", () => {
  assert.equal(
    buildBackendScoringCommandId("mFbon+KFfeNZAx38IYGNz1uL6fk="),
    "event_bUZib24rS0ZmZU5aQXgzOElZR056MXVMNmZrPQ",
  );
});

test("resolveBackendScoringCommandUrl prefers local Dart endpoint in emulator", () => {
  assert.equal(
    resolveBackendScoringCommandUrl(undefined, {
      FUNCTIONS_EMULATOR: "true",
      GCLOUD_PROJECT: "demo-project",
      BACKEND_SCORING_COMMAND_URL: "https://backend.example.com",
    }),
    "http://127.0.0.1:9229/demo-project/asia-southeast1/backend-scoring-command",
  );
});

test("tipWritten: handle posts a compact command payload", async () => {
  const change = createChange(null, {
    tip: "home",
    submittedAtUTC: "2026-01-03T12:00:00Z",
  });
  const logger = new FakeLogger();

  const fetchCalls: Array<{
    url: string;
    init: Parameters<BackendScoringFetchLike>[1];
  }> = [];
  const fetchImpl: BackendScoringFetchLike = async (url, init) => {
    fetchCalls.push({url, init});
    return {
      ok: true,
      status: 200,
      async text() {
        return JSON.stringify({status: "completed"});
      },
    } satisfies BackendScoringFetchResponseLike;
  };

  await handleBackendScoringWrite(
    "tipWritten",
    change,
    {
      eventId: "event-123",
      params: {
        compKey: "comp2026",
        tipperId: "tipper-1",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(fetchCalls.length, 1);
  assert.equal(fetchCalls[0].url, "https://backend.example.com/backendScoringCommand");
  assert.equal(fetchCalls[0].init.method, "POST");
  assert.deepEqual(fetchCalls[0].init.headers, {
    "Content-Type": "application/json",
    "x-backend-scoring-secret": "secret-123",
  });

  const parsedBody = JSON.parse(fetchCalls[0].init.body) as {
    command: BackendScoringCommandPayload;
  };
  assert.deepEqual(parsedBody.command, {
    commandType: "tipWritten",
    compKey: "comp2026",
    tipperId: "tipper-1",
    gameKey: "nrl-01-001",
    sourceEventId: "event-123",
    sourcePath: "/AllTips/comp2026/tipper-1/nrl-01-001",
    scopeKey: "comp:comp2026/game:nrl-01-001/tipper:tipper-1",
    commandId: "event_ZXZlbnQtMTIz",
  });
  assert.equal(logger.warns.length, 0);
  assert.equal(logger.errors.length, 0);
});

test("tipWritten: handle routes to local Dart worker in emulator", async () => {
  const change = createChange(null, {
    tip: "home",
    submittedAtUTC: "2026-01-03T12:00:00Z",
  });
  const logger = new FakeLogger();

  const fetchCalls: Array<{
    url: string;
    init: Parameters<BackendScoringFetchLike>[1];
  }> = [];
  const fetchImpl: BackendScoringFetchLike = async (url, init) => {
    fetchCalls.push({url, init});
    return {
      ok: true,
      status: 200,
      async text() {
        return JSON.stringify({status: "completed"});
      },
    } satisfies BackendScoringFetchResponseLike;
  };

  await handleBackendScoringWrite(
    "tipWritten",
    change,
    {
      eventId: "event-123",
      params: {
        compKey: "comp2026",
        tipperId: "tipper-1",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandSecret: "secret-123",
      logger,
      environment: {
        FUNCTIONS_EMULATOR: "true",
        GCLOUD_PROJECT: "demo-project",
        BACKEND_SCORING_COMMAND_URL: "https://backend.example.com",
      },
    },
  );

  assert.equal(fetchCalls.length, 1);
  assert.equal(
    fetchCalls[0].url,
    "http://127.0.0.1:9229/demo-project/asia-southeast1/backend-scoring-command",
  );
  assert.equal(logger.errors.length, 0);
});

test("tipWritten: handle skips no-op writes", async () => {
  const logger = new FakeLogger();
  const fetchImpl: BackendScoringFetchLike = async () => {
    throw new Error("fetch should not be called");
  };

  await handleBackendScoringWrite(
    "tipWritten",
    createChange(
      {
        tip: "home",
        submittedAtUTC: "2026-01-03T12:00:00Z",
      },
      {
        tip: "home",
        submittedAtUTC: "2026-01-03T12:00:00Z",
      },
    ),
    {
      eventId: "event-123",
      params: {
        compKey: "comp2026",
        tipperId: "tipper-1",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(logger.errors.length, 0);
});

test("tipWritten: handle throws on retryable worker failures", async () => {
  const change = createChange(null, {
    tip: "home",
    submittedAtUTC: "2026-01-03T12:00:00Z",
  });
  const logger = new FakeLogger();

  const fetchImpl: BackendScoringFetchLike = async () => ({
    ok: false,
    status: 500,
    async text() {
      return "internal error";
    },
  });

  await assert.rejects(
    handleBackendScoringWrite(
      "tipWritten",
      change,
      {
        eventId: "event-123",
        params: {
          compKey: "comp2026",
          tipperId: "tipper-1",
          gameKey: "nrl-01-001",
        },
      },
      {
        fetchImpl,
        commandUrl: "https://backend.example.com/backendScoringCommand",
        commandSecret: "secret-123",
        logger,
      },
    ),
    /worker responded with 500/,
  );
});

/**
 * Posts one tip write to a worker that answers with [status] and [body].
 *
 * @param {number} status The worker's HTTP status.
 * @param {string} body The worker's response body.
 * @return {Promise<void>} What the handler returns or throws.
 */
function postTipWriteTo(status: number, body: string): Promise<void> {
  const fetchImpl: BackendScoringFetchLike = async () => ({
    ok: status >= 200 && status < 300,
    status,
    async text() {
      return body;
    },
  });
  return handleBackendScoringWrite(
    "tipWritten",
    createChange(null, {tip: "home"}),
    {
      eventId: "event-1",
      params: {
        compKey: "comp2026",
        tipperId: "tipper-1",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger: new FakeLogger(),
    },
  );
}

test("a worker at its instance limit (429) fails the event so it is retried", async () => {
  await assert.rejects(
    postTipWriteTo(429, "rate exceeded"),
    /worker responded with 429/,
  );
});

test("a rejected command (4xx) is logged, not retried", async () => {
  await postTipWriteTo(403, "forbidden");
});

test("a command still in progress after a dead run is retried, not taken as done", async () => {
  await assert.rejects(
    postTipWriteTo(200, JSON.stringify({status: "started", skipped: true})),
    /still in progress/,
  );
});

test("a replay of a completed command is done", async () => {
  await postTipWriteTo(200, JSON.stringify({status: "completed", skipped: true}));
});

test("every scoring trigger watches its path in its region, with retries and the worker's timeout", () => {
  // The SDK needs a database URL to describe a database trigger.
  process.env.FIREBASE_CONFIG ??= JSON.stringify({
    databaseURL: "https://example-default-rtdb.firebaseio.com",
  });
  const triggers = {
    tipWrittenBackendScoring,
    officialScoreWrittenBackendScoring,
    liveScoreWrittenBackendScoring,
    liveScoreHistoryWrittenBackendScoring,
  };
  const watched = {
    tipWrittenBackendScoring: "AllTips/{compKey}/{tipperId}/{gameKey}",
    officialScoreWrittenBackendScoring: "DAUCompsGames/{compKey}/{gameKey}",
    liveScoreWrittenBackendScoring:
      "Stats/{compKey}/live_scores_backend_v1/{gameKey}/current",
    liveScoreHistoryWrittenBackendScoring:
      "Stats/{compKey}/live_scores_backend_v1/{gameKey}/history/{entryKey}",
  };
  for (const [name, trigger] of Object.entries(triggers)) {
    const endpoint = trigger.__endpoint;
    assert.equal(endpoint.eventTrigger?.retry, true, `${name} retries`);
    assert.equal(endpoint.timeoutSeconds, 300, `${name} timeout`);
    assert.deepEqual(endpoint.region, ["asia-southeast1"], `${name} region`);
    assert.match(
      String(endpoint.eventTrigger?.eventFilters?.resource),
      new RegExp(`/refs/${watched[name as keyof typeof watched]
        .replace(/[{}]/g, "\\$&")}$`),
      `${name} path`,
    );
  }
});

test("officialScoreWritten: handle posts a compact command payload", async () => {
  const change = createChange(
    {
      HomeTeamScore: 12,
      AwayTeamScore: 8,
      DateUtc: "2026-01-03T12:00:00Z",
    },
    {
      HomeTeamScore: 14,
      AwayTeamScore: 8,
      DateUtc: "2026-01-03T12:00:00Z",
    },
  );
  const logger = new FakeLogger();

  const fetchCalls: Array<{
    url: string;
    init: Parameters<BackendScoringFetchLike>[1];
  }> = [];
  const fetchImpl: BackendScoringFetchLike = async (url, init) => {
    fetchCalls.push({url, init});
    return {
      ok: true,
      status: 200,
      async text() {
        return JSON.stringify({status: "completed"});
      },
    } satisfies BackendScoringFetchResponseLike;
  };

  await handleBackendScoringWrite(
    "officialScoreWritten",
    change,
    {
      eventId: "event-456",
      params: {
        compKey: "comp2026",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(fetchCalls.length, 1);
  assert.equal(fetchCalls[0].url, "https://backend.example.com/backendScoringCommand");
  assert.equal(fetchCalls[0].init.method, "POST");
  assert.deepEqual(fetchCalls[0].init.headers, {
    "Content-Type": "application/json",
    "x-backend-scoring-secret": "secret-123",
  });

  const parsedBody = JSON.parse(fetchCalls[0].init.body) as {
    command: BackendScoringCommandPayload;
  };
  assert.deepEqual(parsedBody.command, {
    commandType: "officialScoreWritten",
    compKey: "comp2026",
    gameKey: "nrl-01-001",
    sourceEventId: "event-456",
    sourcePath: "/DAUCompsGames/comp2026/nrl-01-001",
    scopeKey: "comp:comp2026/game:nrl-01-001",
    commandId: "event_ZXZlbnQtNDU2",
  });
  assert.equal(logger.warns.length, 0);
  assert.equal(logger.errors.length, 0);
});

test("liveScoreWritten: handle posts payload", async () => {
  const change = createChange(
    {
      homeInterimScore: 12,
      awayInterimScore: 8,
    },
    {
      homeInterimScore: 12,
      awayInterimScore: 14,
    },
  );
  const logger = new FakeLogger();

  const fetchCalls: Array<{
    url: string;
    init: Parameters<BackendScoringFetchLike>[1];
  }> = [];
  const fetchImpl: BackendScoringFetchLike = async (url, init) => {
    fetchCalls.push({url, init});
    return {
      ok: true,
      status: 200,
      async text() {
        return JSON.stringify({status: "completed"});
      },
    } satisfies BackendScoringFetchResponseLike;
  };

  await handleBackendScoringWrite(
    "liveScoreWritten",
    change,
    {
      eventId: "event-789",
      params: {
        compKey: "comp2026",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(fetchCalls.length, 1);
  assert.equal(fetchCalls[0].url, "https://backend.example.com/backendScoringCommand");
  assert.equal(fetchCalls[0].init.method, "POST");
  assert.deepEqual(fetchCalls[0].init.headers, {
    "Content-Type": "application/json",
    "x-backend-scoring-secret": "secret-123",
  });

  const parsedBody = JSON.parse(fetchCalls[0].init.body) as {
    command: BackendScoringCommandPayload;
  };
  assert.deepEqual(parsedBody.command, {
    commandType: "liveScoreWritten",
    compKey: "comp2026",
    gameKey: "nrl-01-001",
    sourceEventId: "event-789",
    sourcePath: "/Stats/comp2026/live_scores_backend_v1/nrl-01-001/current",
    scopeKey: "comp:comp2026/game:nrl-01-001",
    commandId: "event_ZXZlbnQtNzg5",
  });
  assert.equal(logger.warns.length, 0);
  assert.equal(logger.errors.length, 0);
});

test("liveScoreWritten: handle skips material no-ops", async () => {
  const logger = new FakeLogger();
  const fetchImpl: BackendScoringFetchLike = async () => {
    throw new Error("fetch should not be called");
  };

  await handleBackendScoringWrite(
    "liveScoreWritten",
    createChange(
      {
        homeInterimScore: 12,
        awayInterimScore: 8,
        submittedTimeUTC: "2026-01-03T10:05:00Z",
        tipperID: "tipper-1",
        crowdSourcedScores: [
          {
            submittedTimeUTC: "2026-01-03T10:05:00Z",
            scoreTeam: "home",
            tipperID: "tipper-1",
            interimScore: 12,
            gameComplete: false,
          },
        ],
      },
      {
        homeInterimScore: "12",
        awayInterimScore: "8",
        submittedTimeUTC: "2026-01-03T10:06:00Z",
        tipperID: "tipper-2",
        crowdSourcedScores: [
          {
            submittedTimeUTC: "2026-01-03T10:06:00Z",
            scoreTeam: "home",
            tipperID: "tipper-2",
            interimScore: 12,
            gameComplete: false,
          },
        ],
      },
    ),
    {
      eventId: "event-789",
      params: {
        compKey: "comp2026",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(logger.errors.length, 0);
});

test("liveScoreWritten: handle posts on score change", async () => {
  const logger = new FakeLogger();
  let fetchCalled = false;
  const fetchImpl: BackendScoringFetchLike = async () => {
    fetchCalled = true;
    return {
      ok: true,
      status: 200,
      async text() {
        return JSON.stringify({status: "completed"});
      },
    } satisfies BackendScoringFetchResponseLike;
  };

  await handleBackendScoringWrite(
    "liveScoreWritten",
    createChange(
      {
        homeInterimScore: 12,
        awayInterimScore: 8,
        gameComplete: false,
      },
      {
        homeInterimScore: 12,
        awayInterimScore: 10,
        gameComplete: false,
      },
    ),
    {
      eventId: "event-789",
      params: {
        compKey: "comp2026",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(fetchCalled, true);
  assert.equal(logger.errors.length, 0);
});

test("officialScoreWritten: handle skips no-op score writes", async () => {
  const logger = new FakeLogger();
  const fetchImpl: BackendScoringFetchLike = async () => {
    throw new Error("fetch should not be called");
  };

  await handleBackendScoringWrite(
    "officialScoreWritten",
    createChange(
      {
        HomeTeamScore: 12,
        AwayTeamScore: 8,
      },
      {
        HomeTeamScore: 12,
        AwayTeamScore: 8,
      },
    ),
    {
      eventId: "event-456",
      params: {
        compKey: "comp2026",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(logger.errors.length, 0);
});

test("tipWritten: handle logs and skips when command secret is missing", async () => {
  const change = createChange(null, {
    tip: "home",
    submittedAtUTC: "2026-01-03T12:00:00Z",
  });
  const logger = new FakeLogger();
  let fetchCalled = false;
  const fetchImpl: BackendScoringFetchLike = async () => {
    fetchCalled = true;
    return {
      ok: true,
      status: 200,
      async text() {
        return "";
      },
    } satisfies BackendScoringFetchResponseLike;
  };

  await handleBackendScoringWrite(
    "tipWritten",
    change,
    {
      eventId: "event-123",
      params: {
        compKey: "comp2026",
        tipperId: "tipper-1",
        gameKey: "nrl-01-001",
      },
    },
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      logger,
    },
  );

  assert.equal(fetchCalled, false);
  assert.equal(logger.errors.length, 1);
  assert.match(
    logger.errors[0],
    /missing command secret configuration/,
  );
});

const HISTORY_CONTEXT = {
  eventId: "event-history-1",
  params: {
    compKey: "comp2026",
    gameKey: "nrl-01-001",
    entryKey: "1802914800000000-home",
  },
};

const HISTORY_ENTRY = {
  submittedTimeUTC: "2027-03-07T02:31:00.000Z",
  tipperID: "tipper-1",
  scoreTeam: "home",
  interimScore: 6,
  gameComplete: false,
};

function recordingFetch(
  status = 200,
): {calls: {url: string; body: string}[]; fetchImpl: BackendScoringFetchLike} {
  const calls: {url: string; body: string}[] = [];
  const fetchImpl: BackendScoringFetchLike = async (url, init) => {
    calls.push({url, body: init.body});
    return {
      ok: status >= 200 && status < 300,
      status,
      async text() {
        return "";
      },
    } satisfies BackendScoringFetchResponseLike;
  };
  return {calls, fetchImpl};
}

test("liveScoreHistoryWritten: build names the game and the history", () => {
  const command = buildBackendScoringCommand(
    "liveScoreHistoryWritten",
    {compKey: "comp2026", gameKey: "nrl-01-001"},
    "event-history-1",
  );

  assert.deepEqual(command, {
    commandType: "liveScoreHistoryWritten",
    compKey: "comp2026",
    gameKey: "nrl-01-001",
    sourceEventId: "event-history-1",
    sourcePath: "/Stats/comp2026/live_scores_backend_v1/nrl-01-001/history",
    scopeKey: "comp:comp2026/game:nrl-01-001",
    commandId: buildBackendScoringCommandId("event-history-1"),
  });
});

test("a new history entry posts one aggregation command, not a scoring one", async () => {
  const logger = new FakeLogger();
  const {calls, fetchImpl} = recordingFetch();

  await handleBackendScoringWrite(
    "liveScoreHistoryWritten",
    createChange(null, HISTORY_ENTRY),
    HISTORY_CONTEXT,
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(calls.length, 1);
  const body = JSON.parse(calls[0].body) as {
    command: BackendScoringCommandPayload;
  };
  assert.equal(body.command.commandType, "liveScoreHistoryWritten");
  assert.equal(body.command.compKey, "comp2026");
  assert.equal(body.command.gameKey, "nrl-01-001");
  assert.equal(logger.errors.length, 0);
});

test("a corrected or removed history entry posts too: the snapshot is rebuilt", async () => {
  const {calls, fetchImpl} = recordingFetch();
  const deps = {
    fetchImpl,
    commandUrl: "https://backend.example.com/backendScoringCommand",
    commandSecret: "secret-123",
    logger: new FakeLogger(),
  };

  await handleBackendScoringWrite(
    "liveScoreHistoryWritten",
    createChange(HISTORY_ENTRY, {...HISTORY_ENTRY, interimScore: 12}),
    HISTORY_CONTEXT,
    deps,
  );
  await handleBackendScoringWrite(
    "liveScoreHistoryWritten",
    createChange(HISTORY_ENTRY, null),
    {...HISTORY_CONTEXT, eventId: "event-history-2"},
    deps,
  );

  assert.equal(calls.length, 2);
});

test("a history write that changes nothing posts nothing", async () => {
  const {calls, fetchImpl} = recordingFetch();

  await handleBackendScoringWrite(
    "liveScoreHistoryWritten",
    createChange(HISTORY_ENTRY, {...HISTORY_ENTRY}),
    HISTORY_CONTEXT,
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger: new FakeLogger(),
    },
  );

  assert.equal(calls.length, 0);
});

test("a history event without its game posts nothing and says so", async () => {
  const logger = new FakeLogger();
  const {calls, fetchImpl} = recordingFetch();

  await handleBackendScoringWrite(
    "liveScoreHistoryWritten",
    createChange(null, HISTORY_ENTRY),
    {eventId: "event-history-3", params: {compKey: "comp2026"}},
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      commandSecret: "secret-123",
      logger,
    },
  );

  assert.equal(calls.length, 0);
  assert.equal(logger.errors.length, 1);
  assert.match(logger.errors[0], /missing context param gameKey/);
});

test("a worker that is down fails the history event so it can be retried", async () => {
  const {fetchImpl} = recordingFetch(503);

  await assert.rejects(
    handleBackendScoringWrite(
      "liveScoreHistoryWritten",
      createChange(null, HISTORY_ENTRY),
      HISTORY_CONTEXT,
      {
        fetchImpl,
        commandUrl: "https://backend.example.com/backendScoringCommand",
        commandSecret: "secret-123",
        logger: new FakeLogger(),
      },
    ),
    /worker responded with 503/,
  );
});

test("a history event with no command secret posts nothing", async () => {
  const logger = new FakeLogger();
  const {calls, fetchImpl} = recordingFetch();

  await handleBackendScoringWrite(
    "liveScoreHistoryWritten",
    createChange(null, HISTORY_ENTRY),
    HISTORY_CONTEXT,
    {
      fetchImpl,
      commandUrl: "https://backend.example.com/backendScoringCommand",
      logger,
      environment: {},
    },
  );

  assert.equal(calls.length, 0);
  assert.match(logger.errors[0], /missing command secret configuration/);
});
