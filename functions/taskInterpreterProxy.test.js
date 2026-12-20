const test = require("node:test");
const assert = require("node:assert/strict");

const { interpretTaskAssistantRequest } = require("./taskInterpreterProxy");

function successFetch(content, assertions = () => {}) {
  return async (url, options) => {
    assertions(url, options);
    return {
      ok: true,
      status: 200,
      json: async () => ({
        choices: [{ message: { content } }],
      }),
    };
  };
}

function failureFetch(status, payload = { error: { message: "provider failed" } }) {
  return async () => ({
    ok: false,
    status,
    json: async () => payload,
  });
}

const feedLuna = {
  id: "task-luna",
  title: "Feed Luna",
  category: "feeding",
  isOverdue: true,
  isDueToday: false,
  cats: [{ id: "cat-luna", name: "Luna" }],
};

const feedMochi = {
  id: "task-mochi",
  title: "Feed Mochi",
  category: "feeding",
  isOverdue: false,
  isDueToday: true,
  cats: [{ id: "cat-mochi", name: "Mochi" }],
};

const baseOptions = {
  user: { uid: "user-1" },
  provider: "groq",
  model: "test-model",
  groqApiKey: "groq-key",
};

test("rejects unauthenticated requests", async () => {
  await assert.rejects(
    () => interpretTaskAssistantRequest({
      ...baseOptions,
      user: null,
      data: { text: "I fed the cats", tasks: [feedLuna] },
      fetchImpl: successFetch(JSON.stringify({ match: "none" })),
    }),
    /Authentication is required/
  );
});

test("missing provider secret returns configuration error", async () => {
  await assert.rejects(
    () => interpretTaskAssistantRequest({
      ...baseOptions,
      groqApiKey: "",
      data: { text: "I fed the cats", tasks: [feedLuna] },
      fetchImpl: successFetch(JSON.stringify({ match: "none" })),
    }),
    /GROQ_API_KEY is not configured/
  );
});

test("empty task list short-circuits to none without calling the provider", async () => {
  let called = false;
  const result = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed the cats", tasks: [] },
    fetchImpl: async () => {
      called = true;
      throw new Error("should not be called");
    },
  });

  assert.deepEqual(result, { match: "none" });
  assert.equal(called, false);
});

test("confirmed match sends json-mode request and returns validated result", async () => {
  const result = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed Luna", referenceDate: "2026-07-17T10:00:00Z", tasks: [feedLuna, feedMochi] },
    fetchImpl: successFetch(
      JSON.stringify({ match: "confirmed", command: "complete", taskId: "task-luna", catIds: ["cat-luna"] }),
      (url, options) => {
        assert.equal(url, "https://api.groq.com/openai/v1/chat/completions");
        assert.equal(options.headers.Authorization, "Bearer groq-key");
        const body = JSON.parse(options.body);
        assert.equal(body.model, "test-model");
        assert.equal(body.temperature, 0);
        assert.deepEqual(body.response_format, { type: "json_object" });
        assert.equal(body.messages[0].role, "system");
        assert.equal(body.messages[1].role, "user");
        assert.match(body.messages[1].content, /task-luna/);
      }
    ),
  });

  assert.deepEqual(result, {
    match: "confirmed",
    command: "complete",
    taskId: "task-luna",
    catIds: ["cat-luna"],
    postponeMinutes: null,
    completedForDate: null,
    completedAtTime: null,
    notes: null,
  });
});

test("hallucinated taskId is rejected even though the shape is otherwise valid", async () => {
  await assert.rejects(
    () => interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna", tasks: [feedLuna] },
      fetchImpl: successFetch(JSON.stringify({ match: "confirmed", command: "complete", taskId: "task-invented" })),
    }),
    /unknown task/
  );
});

test("catIds are filtered to only ids belonging to the matched task", async () => {
  const result = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed the cats", tasks: [feedLuna, feedMochi] },
    fetchImpl: successFetch(
      JSON.stringify({ match: "confirmed", command: "complete", taskId: "task-luna", catIds: ["cat-luna", "cat-mochi"] })
    ),
  });

  assert.deepEqual(result.catIds, ["cat-luna"]);
});

test("completedForDate passes yesterday and today through and drops anything else", async () => {
  const run = async (completedForDate, command = "complete") => {
    const result = await interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna", tasks: [feedLuna] },
      fetchImpl: successFetch(
        JSON.stringify({ match: "confirmed", command, taskId: "task-luna", completedForDate })
      ),
    });
    return result.completedForDate;
  };

  assert.equal(await run("yesterday"), "yesterday");
  assert.equal(await run("today"), "today");
  assert.equal(await run("tomorrow"), null);
  assert.equal(await run(null), null);
  assert.equal(await run("today", "open"), null);
});

test("completedAtTime passes wall-clock HH:mm with a named day and drops anything else", async () => {
  const run = async (completedAtTime, { completedForDate = "yesterday", command = "complete" } = {}) => {
    const result = await interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna yesterday at 9", tasks: [feedLuna] },
      fetchImpl: successFetch(
        JSON.stringify({ match: "confirmed", command, taskId: "task-luna", completedForDate, completedAtTime })
      ),
    });
    return result.completedAtTime;
  };

  assert.equal(await run("09:00"), "09:00");
  assert.equal(await run("00:00"), "00:00");
  assert.equal(await run("23:59"), "23:59");
  // Not 24-hour wall-clock "HH:mm" text.
  assert.equal(await run("9:00"), null);
  assert.equal(await run("24:00"), null);
  assert.equal(await run("12:60"), null);
  assert.equal(await run("09:00:00"), null);
  assert.equal(await run("9 am"), null);
  // An instant carries a zone the server cannot know: never accepted.
  assert.equal(await run("2026-11-17T09:00:00Z"), null);
  assert.equal(await run(900), null);
  assert.equal(await run(null), null);
  // RegExp.test coerces an array to its text, so a one-item array would pass without a type check.
  assert.equal(await run(["09:00"]), null);
  // A time belongs to a named day, and only a complete command has one.
  assert.equal(await run("09:00", { completedForDate: null }), null);
  assert.equal(await run("09:00", { command: "open" }), null);
});

test("the prompt asks for completedAtTime as 24-hour HH:mm text", async () => {
  await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed Luna yesterday at 9", tasks: [feedLuna] },
    fetchImpl: successFetch(
      JSON.stringify({ match: "none" }),
      (url, options) => {
        const system = JSON.parse(options.body).messages[0].content;
        assert.match(system, /completedAtTime/);
        assert.match(system, /"completedAtTime":"HH:mm\|null"/);
      }
    ),
  });
});

test("the prompt tells the model it may answer today", async () => {
  await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed Luna today", tasks: [feedLuna] },
    fetchImpl: successFetch(
      JSON.stringify({ match: "none" }),
      (url, options) => {
        const system = JSON.parse(options.body).messages[0].content;
        assert.match(system, /"today" only if the user explicitly says today/);
        assert.match(system, /yesterday\|today\|null/);
      }
    ),
  });
});

test("postpone command defaults minutes and clamps out-of-range values", async () => {
  const withoutDuration = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "remind me about Luna later", tasks: [feedLuna] },
    fetchImpl: successFetch(JSON.stringify({ match: "confirmed", command: "postpone", taskId: "task-luna" })),
  });
  assert.equal(withoutDuration.postponeMinutes, 30);

  const clamped = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "remind me about Luna in 3 days", tasks: [feedLuna] },
    fetchImpl: successFetch(
      JSON.stringify({ match: "confirmed", command: "postpone", taskId: "task-luna", postponeMinutes: 999999 })
    ),
  });
  assert.equal(clamped.postponeMinutes, 24 * 60);
});

test("clarify returns only candidate ids present in the sent task list", async () => {
  const result = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed the cats", tasks: [feedLuna, feedMochi] },
    fetchImpl: successFetch(
      JSON.stringify({
        match: "clarify",
        command: "complete",
        candidateTaskIds: ["task-luna", "task-mochi", "task-invented"],
      })
    ),
  });

  assert.deepEqual(result, { match: "clarify", command: "complete", candidateTaskIds: ["task-luna", "task-mochi"] });
});

test("clarify degrades to none when fewer than two candidates survive validation", async () => {
  const result = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed the cats", tasks: [feedLuna, feedMochi] },
    fetchImpl: successFetch(
      JSON.stringify({ match: "clarify", command: "complete", candidateTaskIds: ["task-luna", "task-invented"] })
    ),
  });

  assert.deepEqual(result, { match: "none" });
});

test("malformed JSON from the model surfaces as a data-loss error", async () => {
  await assert.rejects(
    () => interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna", tasks: [feedLuna] },
      fetchImpl: successFetch("not json at all"),
    }),
    (error) => error.code === "data-loss"
  );
});

test("provider rate-limit response maps to resource-exhausted", async () => {
  await assert.rejects(
    () => interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna", tasks: [feedLuna] },
      fetchImpl: failureFetch(429),
    }),
    (error) => error.code === "resource-exhausted"
  );
});

test("task list is capped and unknown categories fall back to general", async () => {
  const manyTasks = Array.from({ length: 90 }, (_, index) => ({
    id: `task-${index}`,
    title: `Task ${index}`,
    category: "not-a-real-category",
    cats: [],
  }));

  const result = await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "do something", tasks: manyTasks },
    fetchImpl: successFetch(JSON.stringify({ match: "confirmed", command: "complete", taskId: "task-0" }), (url, options) => {
      const body = JSON.parse(options.body);
      const parsedTasks = JSON.parse(body.messages[1].content).tasks;
      assert.equal(parsedTasks.length, 60);
      assert.equal(parsedTasks[0].category, "general");
    }),
  });

  assert.equal(result.taskId, "task-0");
});

test("Groq default model is a live gpt-oss model with low reasoning effort", async () => {
  // llama-3.3-70b-versatile was decommissioned by Groq on 2026-08-16; calls to it failed (2026-11-12).
  await interpretTaskAssistantRequest({
    ...baseOptions,
    model: undefined,
    data: { text: "I fed Luna", referenceDate: "2026-07-17T10:00:00Z", tasks: [feedLuna] },
    fetchImpl: successFetch(JSON.stringify({ match: "none" }), (url, options) => {
      const body = JSON.parse(options.body);
      assert.equal(body.model, "openai/gpt-oss-120b");
      assert.equal(body.reasoning_effort, "low");
    }),
  });
});

test("a non-gpt-oss model gets no reasoning_effort field", async () => {
  await interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed Luna", referenceDate: "2026-07-17T10:00:00Z", tasks: [feedLuna] },
    fetchImpl: successFetch(JSON.stringify({ match: "none" }), (url, options) => {
      assert.equal(JSON.parse(options.body).reasoning_effort, undefined);
    }),
  });
});

// The model's answer is untrusted input. Each test below pins one way the proxy refuses or narrows it
// (found as surviving mutants in a Stryker run, 2026-12-20).
function interpretWith(content, tasks = [feedLuna, feedMochi]) {
  return interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed the cats", tasks },
    fetchImpl: successFetch(typeof content === "string" ? content : JSON.stringify(content)),
  });
}

test("a match value outside confirmed, clarify and none is refused, not read as confirmed", async () => {
  await assert.rejects(
    () => interpretWith({ match: "probably", command: "complete", taskId: "task-luna" }),
    (error) => error.code === "data-loss" && error.details.reason === "invalid-shape"
  );
});

test("a command outside complete, postpone and open is refused for a confirmed match", async () => {
  await assert.rejects(
    () => interpretWith({ match: "confirmed", command: "delete", taskId: "task-luna" }),
    (error) => error.code === "data-loss" && /invalid command/.test(error.message)
  );
});

test("a JSON answer that is not an object is refused as an invalid shape", async () => {
  for (const content of ["42", "null", "\"confirmed\""]) {
    await assert.rejects(
      () => interpretWith(content),
      (error) => error.code === "data-loss" && /not a JSON object/.test(error.message),
      content
    );
  }
});

test("a none answer from the model is passed on as none, with no other field", async () => {
  assert.deepEqual(await interpretWith({ match: "none", command: "complete", taskId: "task-luna" }), { match: "none" });
});

test("a clarify answer drops repeated candidate ids before it counts them", async () => {
  assert.deepEqual(
    await interpretWith({ match: "clarify", command: "complete", candidateTaskIds: ["task-luna", "task-luna"] }),
    { match: "none" }
  );
  assert.deepEqual(
    await interpretWith({ match: "clarify", command: "open", candidateTaskIds: ["task-mochi", "task-luna", "task-mochi"] }),
    { match: "clarify", command: "open", candidateTaskIds: ["task-mochi", "task-luna"] }
  );
});

test("candidate and cat ids that are not lists are read as empty lists", async () => {
  assert.deepEqual(
    await interpretWith({ match: "clarify", command: "complete", candidateTaskIds: "task-luna,task-mochi" }),
    { match: "none" }
  );
  const result = await interpretWith({ match: "confirmed", command: "complete", taskId: "task-luna", catIds: "cat-luna" });
  assert.deepEqual(result.catIds, []);
});

test("an answer in a json code fence, with or without the tag, is read; text after the fence is not", async () => {
  const answer = JSON.stringify({ match: "confirmed", command: "open", taskId: "task-mochi" });
  for (const content of ["```json\n" + answer + "\n```", "  ```\n" + answer + "\n```  ", "```JSON " + answer + "```"]) {
    const result = await interpretWith(content);
    assert.equal(result.taskId, "task-mochi", content);
  }
  await assert.rejects(
    () => interpretWith("```json\n" + answer + "\n``` I hope this helps"),
    (error) => error.code === "data-loss" && error.details.reason === "parsing"
  );
});

// What the app sends is untrusted too: it bounds what reaches the provider (and what it costs).
function sentPayload(data) {
  let sent;
  return interpretTaskAssistantRequest({
    ...baseOptions,
    data,
    fetchImpl: successFetch(JSON.stringify({ match: "none" }), (url, options) => {
      sent = JSON.parse(JSON.parse(options.body).messages[1].content);
    }),
  }).then(() => sent);
}

test("the request text is required, whitespace is collapsed, and over 300 characters is refused", async () => {
  for (const text of [undefined, 42, "   \n\t "]) {
    await assert.rejects(
      () => sentPayload({ text, tasks: [feedLuna] }),
      (error) => error.code === "invalid-argument" && error.message === "text is required.",
      String(text)
    );
  }
  assert.equal((await sentPayload({ text: "  I   fed\n\nLuna ", tasks: [feedLuna] })).request, "I fed Luna");
  assert.equal((await sentPayload({ text: "a".repeat(300), tasks: [feedLuna] })).request.length, 300);
  await assert.rejects(
    () => sentPayload({ text: "a".repeat(301), tasks: [feedLuna] }),
    (error) => error.code === "invalid-argument" && error.message === "text is too long."
  );
});

test("a valid reference date is sent as ISO, and a missing or invalid one becomes now", async () => {
  assert.equal(
    (await sentPayload({ text: "I fed Luna", referenceDate: "2026-07-17T13:00:00+03:00", tasks: [feedLuna] })).referenceDate,
    "2026-07-17T10:00:00.000Z"
  );
  for (const referenceDate of [undefined, "not a date", 1752746400000]) {
    const before = Date.now();
    const sent = Date.parse((await sentPayload({ text: "I fed Luna", referenceDate, tasks: [feedLuna] })).referenceDate);
    assert.ok(sent >= before && sent <= Date.now(), String(referenceDate));
  }
});

test("tasks without an id or title, and non-objects, are dropped; the rest are trimmed and capped", async () => {
  const cats = Array.from({ length: 12 }, (_, index) => ({ id: `cat-${index}`, name: ` ${"n".repeat(120)} ` }));
  const sent = await sentPayload({
    text: "I fed the cats",
    tasks: [
      null,
      "task-x",
      { id: "", title: "No id" },
      { id: "task-no-title", title: "   " },
      { id: 7, title: "Numeric id" },
      { id: "task-a", title: ` ${"T".repeat(250)} `, category: "water", isOverdue: "yes", isDueToday: true, cats },
      { id: "task-b", title: "Brush", category: "grooming", isOverdue: true, cats: [{ id: "c1" }, null, { id: "c2", name: "Mochi" }] },
      { id: "task-c", title: "No cats list", cats: "cat-1" },
    ],
  });

  assert.deepEqual(sent.tasks.map((task) => task.id), ["task-a", "task-b", "task-c"]);
  const [a, b, c] = sent.tasks;
  assert.equal(a.title, "T".repeat(200));
  assert.equal(a.category, "water");
  assert.equal(a.isOverdue, false);
  assert.equal(a.isDueToday, true);
  assert.equal(a.cats.length, 10);
  assert.equal(a.cats[0].name, "n".repeat(100));
  assert.deepEqual(b.cats, [{ id: "c2", name: "Mochi" }]);
  assert.equal(b.isOverdue, true);
  assert.equal(b.isDueToday, false);
  assert.deepEqual(c.cats, []);
});

test("a task list that is not an array, or has no valid task, short-circuits to none", async () => {
  let called = false;
  for (const tasks of ["task-luna", { id: "task-luna" }, [{ id: "", title: "x" }]]) {
    const result = await interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna", tasks },
      fetchImpl: async () => { called = true; throw new Error("provider must not be called"); },
    });
    assert.deepEqual(result, { match: "none" });
  }
  assert.equal(called, false);
});

test("provider errors map to a code and a reason the logs can tell apart", () => {
  const { mapProviderHTTPError } = require("./taskInterpreterProxy");
  const cases = [
    [401, "unauthenticated", "api-key-invalid"],
    [403, "permission-denied", "provider-permission-denied"],
    [429, "resource-exhausted", "rate-limit"],
    [500, "unavailable", "server-error"],
    [599, "unavailable", "server-error"],
    [499, "invalid-argument", "provider-invalid-request"],
    [600, "invalid-argument", "provider-invalid-request"],
  ];
  for (const [status, code, reason] of cases) {
    const error = mapProviderHTTPError(status, { error: { message: "upstream says no" } });
    assert.equal(error.code, code, String(status));
    assert.equal(error.details.reason, reason, String(status));
  }
  assert.equal(mapProviderHTTPError(403, { error: { message: "upstream says no" } }).message, "upstream says no");
  assert.equal(mapProviderHTTPError(400, {}).message, "AI provider request failed.");
  assert.equal(mapProviderHTTPError(503, {}).details.status, 503);
});

function sentRequest(options = {}) {
  let sent;
  return interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed Luna", tasks: [feedLuna] },
    ...options,
    fetchImpl: successFetch(JSON.stringify({ match: "none" }), (url, request) => {
      sent = { url, request, body: JSON.parse(request.body) };
    }),
  }).then(() => sent);
}

test("each provider call is a POST capped at 300 tokens, deterministic and not streamed", async () => {
  const { request, body } = await sentRequest();
  assert.equal(request.method, "POST");
  assert.equal(request.headers["Content-Type"], "application/json");
  assert.equal(body.max_tokens, 300);
  assert.equal(body.temperature, 0);
  assert.equal(body.top_p, 1);
  assert.equal(body.stream, false);
  assert.match(body.messages[0].content, /classifier for a cat-care task assistant/);
  assert.deepEqual(JSON.parse(body.messages[1].content).tasks.map((task) => task.id), ["task-luna"]);
});

test("the provider name, key and model are trimmed; an unknown provider or blank key is a configuration error", async () => {
  const { request, body } = await sentRequest({ provider: " GROQ ", groqApiKey: "  groq-key  ", model: "  test-model " });
  assert.equal(request.headers.Authorization, "Bearer groq-key");
  assert.equal(body.model, "test-model");
  assert.equal((await sentRequest({ model: "   " })).body.model, "openai/gpt-oss-120b");
  assert.equal((await sentRequest({ provider: 7 })).url, "https://api.groq.com/openai/v1/chat/completions");

  await assert.rejects(
    () => sentRequest({ provider: "openai" }),
    (error) => error.code === "failed-precondition" && error.details.reason === "configuration"
      && error.message === "AI provider is not configured."
  );
  await assert.rejects(
    () => sentRequest({ groqApiKey: "   " }),
    (error) => error.code === "failed-precondition" && error.details.reason === "configuration"
  );
});

test("a network failure, an unreadable body and an empty answer each surface as their own error", async () => {
  const call = (fetchImpl) => interpretTaskAssistantRequest({
    ...baseOptions,
    data: { text: "I fed Luna", tasks: [feedLuna] },
    fetchImpl,
  });

  await assert.rejects(
    () => call(async () => { throw new Error("socket hang up"); }),
    (error) => error.code === "unavailable" && error.details.reason === "network"
  );
  await assert.rejects(
    () => call(async () => ({ ok: true, status: 200, json: async () => { throw new SyntaxError("bad json"); } })),
    (error) => error.code === "data-loss" && error.details.reason === "parsing"
  );
  for (const payload of [{}, { choices: [] }, { choices: [{ message: { content: "  " } }] }, { choices: [{ message: { content: 5 } }] }]) {
    await assert.rejects(
      () => call(async () => ({ ok: true, status: 200, json: async () => payload })),
      (error) => error.code === "data-loss" && error.details.reason === "invalid-response",
      JSON.stringify(payload)
    );
  }
});

test("every known category is kept as sent", async () => {
  const categories = ["feeding", "water", "medication", "grooming", "health", "exercise", "litter", "vet", "general"];
  const sent = await sentPayload({
    text: "I did it",
    tasks: categories.map((category, index) => ({ id: `task-${index}`, title: category, category })),
  });
  assert.deepEqual(sent.tasks.map((task) => task.category), categories);
});

test("notes from the model are trimmed, whitespace collapsed, cut at 300, and dropped when empty", async () => {
  const notesFor = async (notes) => (await interpretWith({ match: "confirmed", command: "complete", taskId: "task-luna", notes })).notes;
  assert.equal(await notesFor("  gave   the\n pill "), "gave the pill");
  assert.equal(await notesFor("x".repeat(350)), "x".repeat(300));
  assert.equal(await notesFor("   "), null);
  assert.equal(await notesFor(12), null);
});

test("malformed values that would crash the proxy are refused or dropped instead", async () => {
  const sent = await sentPayload({
    text: "I fed the cats",
    tasks: [{ id: "   ", title: "Blank id" }, { id: "task-n", title: 5 }, feedLuna],
  });
  assert.deepEqual(sent.tasks.map((task) => task.id), ["task-luna"]);

  await assert.rejects(
    () => sentRequest({ groqApiKey: undefined }),
    (error) => error.code === "failed-precondition" && error.details.reason === "configuration"
  );
  await assert.rejects(
    () => interpretTaskAssistantRequest({
      ...baseOptions,
      data: { text: "I fed Luna", tasks: [feedLuna] },
      fetchImpl: failureFetch(500, null),
    }),
    (error) => error.code === "unavailable" && error.message === "AI provider server error."
  );
});
