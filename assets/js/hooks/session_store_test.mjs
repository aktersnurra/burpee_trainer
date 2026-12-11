import assert from "node:assert/strict";
import test from "node:test";

import { createSessionStore, openSessionStore } from "./session_store.mjs";

function memoryEngine() {
  const stores = new Map();
  const bucket = (name) => {
    if (!stores.has(name)) stores.set(name, new Map());
    return stores.get(name);
  };
  const normalize = (key) => (Array.isArray(key) ? JSON.stringify(key) : key);
  const keyFor = (name, value) => {
    if (name === "completion_drafts")
      return [value.session_id, value.content_hash];
    if (name === "pose_trace_chunks")
      return [value.session_id, value.chunk_index];
    return value.session_id;
  };

  return {
    async put(name, value) {
      bucket(name).set(normalize(keyFor(name, value)), structuredClone(value));
    },
    async putTraceChunk(value) {
      bucket("pose_trace_chunks").set(normalize(keyFor("pose_trace_chunks", value)), structuredClone(value));
    },
    async delete(name, key) {
      bucket(name).delete(normalize(key));
    },
    async all(name) {
      return [...bucket(name).values()].map((value) => structuredClone(value));
    },
    async listReadyTraceUploads() {
      const uploads = [...bucket("trace_uploads").values()].map((value) => structuredClone(value));
      for (const chunk of bucket("pose_trace_chunks").values()) {
        if (!uploads.some((upload) => upload.session_id === chunk.session_id)) {
          uploads.push({ session_id: chunk.session_id, client_session_id: chunk.client_session_id });
        }
      }
      return uploads;
    },
    async readTraceChunkBatch(sessionId, takeChunk) {
      const chunks = [...bucket("pose_trace_chunks").values()]
        .filter((chunk) => chunk.session_id === sessionId)
        .sort((a, b) => a.chunk_index - b.chunk_index);
      for (const chunk of chunks) if (!takeChunk(chunk)) return { hasMore: true };
      return { hasMore: false };
    },
    async deleteTraceChunks(sessionId, indexes) {
      for (const index of indexes) bucket("pose_trace_chunks").delete(normalize([sessionId, index]));
    },
    async discardSession(sessionId, contentHash) {
      bucket("completion_drafts").delete(normalize([sessionId, contentHash]));
      bucket("trace_uploads").delete(sessionId);
      for (const [key, chunk] of bucket("pose_trace_chunks")) {
        if (chunk.session_id === sessionId) bucket("pose_trace_chunks").delete(key);
      }
    },
    async finalizeServerCompletion(sessionId, contentHash, clientSessionId) {
      const chunks = [...bucket("pose_trace_chunks").values()];
      const traceReady = chunks.some((chunk) => chunk.session_id === sessionId);
      if (traceReady) {
        bucket("trace_uploads").set(sessionId, {
          session_id: sessionId,
          client_session_id: clientSessionId,
        });
      }
      bucket("completion_drafts").delete(normalize([sessionId, contentHash]));
      return { traceReady };
    },
    async settleAcknowledgedFinalUpload(sessionId, indexes) {
      for (const index of indexes) {
        bucket("pose_trace_chunks").delete(normalize([sessionId, index]));
      }
      bucket("trace_uploads").delete(sessionId);
    },
  };
}

async function traceChunks(store, sessionId) {
  const chunks = [];
  await store.readTraceChunkBatch(sessionId, (chunk) => { chunks.push(chunk); return true; });
  return chunks;
}

function fakeIndexedDbHarness({ oldVersion = 0, initialSchema = [] } = {}) {
  const schema = new Map(initialSchema);
  const deleted = [];
  const database = {
    objectStoreNames: {
      contains(name) {
        return schema.has(name);
      },
    },
    deleteObjectStore(name) {
      deleted.push(name);
      schema.delete(name);
    },
    createObjectStore(name, options) {
      schema.set(name, options);
    },
    transaction() {
      throw new Error("schema tests must not open a transaction");
    },
  };

  return {
    indexedDB: {
      open(name, version) {
        const request = { result: database, error: null, name, version };
        queueMicrotask(() => {
          request.onupgradeneeded?.({ oldVersion, newVersion: version });
          request.onsuccess?.();
        });
        return request;
      },
    },
    schema,
    deleted,
  };
}

const keyRanges = {
  bound: (lower, upper) => ({ lower, upper }),
};
globalThis.IDBKeyRange = keyRanges;

function statefulIndexedDbHarness({ failDeleteKey = null } = {}) {
  const metrics = { cursorValues: 0, traceGetAll: 0, gets: 0, counts: [] };
  let remainingForcedFailures = failDeleteKey === null ? 0 : 1;
  const storeNames = [
    "completion_drafts",
    "pose_trace_chunks",
    "trace_uploads",
    "trace_next_indexes",
  ];
  const committed = new Map(storeNames.map((name) => [name, new Map()]));
  const normalize = (key) => (Array.isArray(key) ? JSON.stringify(key) : key);
  const keyFor = (name, value) => {
    if (name === "completion_drafts") {
      return [value.session_id, value.content_hash];
    }
    if (name === "pose_trace_chunks") {
      return [value.session_id, value.chunk_index];
    }
    return value.session_id;
  };
  const cloneMap = (values) =>
    new Map([...values].map(([key, value]) => [key, structuredClone(value)]));

  const database = {
    objectStoreNames: {
      contains(name) {
        return committed.has(name);
      },
    },
    createObjectStore() {
      throw new Error("version 2 schema already exists");
    },
    deleteObjectStore() {
      throw new Error("version 2 schema must not be replaced");
    },
    transaction(requestedStoreNames, mode) {
      assert.ok(["readonly", "readwrite"].includes(mode));
      const names = Array.isArray(requestedStoreNames)
        ? requestedStoreNames
        : [requestedStoreNames];
      const working = new Map(
        names.map((name) => [name, cloneMap(committed.get(name))]),
      );
      let pending = 0;
      let settled = false;
      let completionQueued = false;

      const transaction = {
        error: null,
        abort() {
          settled = true;
          queueMicrotask(() => transaction.onabort?.());
        },
        objectStore(name) {
          assert.equal(names.includes(name), true);
          const values = working.get(name);

          return {
            getAll() {
              if (name === "pose_trace_chunks") {
                metrics.traceGetAll += 1;
                throw new Error("whole-store pose getAll is forbidden");
              }
              return request(() =>
                [...values.values()].map((value) => structuredClone(value)),
              );
            },
            getAllKeys() {
              return request(() => [...values.values()]
                .map((value) => keyFor(name, value))
                .sort((a, b) => (a[0] - b[0]) || (a[1] - b[1])));
            },
            get(key) {
              metrics.gets += 1;
              return request(() => structuredClone(values.get(normalize(key))));
            },
            count(range) {
              metrics.counts.push(range);
              return request(() => [...values.values()].filter((value) => inRange(value, range)).length);
            },
            openCursor(range, direction) {
              const entries = [...values.values()]
                .filter((value) => inRange(value, range))
                .sort((a, b) => direction === "prev" ? b.chunk_index - a.chunk_index : a.chunk_index - b.chunk_index);
              let index = 0;
              const cursorRequest = { result: undefined, error: null };
              const advance = () => request(() => index < entries.length ? {
                get value() { metrics.cursorValues += 1; return structuredClone(entries[index]); },
                continue() { index += 1; advance(); },
              } : null, false, cursorRequest);
              advance();
              return cursorRequest;
            },
            put(value) {
              return request(() => {
                values.set(
                  normalize(keyFor(name, value)),
                  structuredClone(value),
                );
                return keyFor(name, value);
              });
            },
            delete(key) {
              const normalized = normalize(key);
              return request(
                () => {
                  if (key?.lower) {
                    for (const [entryKey, value] of values) {
                      if (inRange(value, key)) values.delete(entryKey);
                    }
                  } else values.delete(normalized);
                  return undefined;
                },
                failDeleteKey === `${name}:${normalized}` &&
                  remainingForcedFailures-- > 0,
              );
            },
          };
        },
      };

      function inRange(value, range) {
        return value.session_id === range.lower[0] &&
          value.chunk_index >= range.lower[1] && value.chunk_index <= range.upper[1];
      }

      function request(operation, fail = false, existingRequest = null) {
        const indexedDbRequest = existingRequest || { result: undefined, error: null };
        pending += 1;
        queueMicrotask(() => {
          if (settled) return;

          if (fail) {
            indexedDbRequest.error = new Error("forced transaction abort");
            transaction.error = indexedDbRequest.error;
            indexedDbRequest.onerror?.();
            settled = true;
            queueMicrotask(() => transaction.onabort?.());
            return;
          }

          indexedDbRequest.result = operation();
          indexedDbRequest.onsuccess?.();
          pending -= 1;
          queueCompletion();
        });
        return indexedDbRequest;
      }

      function queueCompletion() {
        if (completionQueued || settled) return;
        completionQueued = true;
        queueMicrotask(() => {
          completionQueued = false;
          if (settled || pending !== 0) return;
          settled = true;
          for (const name of names) {
            committed.set(name, working.get(name));
          }
          transaction.oncomplete?.();
        });
      }

      return transaction;
    },
  };

  return {
    metrics,
    indexedDB: {
      open() {
        const request = { result: database, error: null };
        queueMicrotask(() => request.onsuccess?.());
        return request;
      },
    },
    seed(name, value) {
      committed
        .get(name)
        .set(normalize(keyFor(name, value)), structuredClone(value));
    },
    values(name) {
      return [...committed.get(name).values()].map((value) =>
        structuredClone(value),
      );
    },
  };
}

test("drafts are keyed only by exact session ID and content hash", async () => {
  const originalNow = Date.now;
  const timestamps = [100, 200, 300, 400];
  Date.now = () => timestamps.shift();
  try {
    const store = createSessionStore(memoryEngine());
    await store.saveDraft({
      session_id: 7,
      content_hash: "abc",
      client_session_id: "server-client",
      burpee_count_actual: 12,
    });
    await store.saveDraft({
      session_id: 7,
      content_hash: "def",
      client_session_id: "server-client",
      burpee_count_actual: 99,
    });
    await store.saveDraft({
      session_id: 8,
      content_hash: "abc",
      client_session_id: "other-client",
      burpee_count_actual: 50,
    });
    await store.saveDraft({
      plan_id: 7,
      program_hash: "abc",
      client_session_id: "legacy-client",
      burpee_count_actual: 77,
    });

    const draft = await store.loadDraft({ sessionId: 7, contentHash: "abc" });
    assert.equal(draft.burpee_count_actual, 12);
    assert.equal(draft.client_session_id, "server-client");
    assert.equal(
      await store.loadDraft({ sessionId: 8, contentHash: "def" }),
      null,
    );
    assert.equal(
      await store.loadDraft({ sessionId: 7, contentHash: "missing" }),
      null,
    );
  } finally {
    Date.now = originalNow;
  }
});

test("trace chunks and ready uploads carry the same server session and client IDs", async () => {
  const store = createSessionStore(memoryEngine());
  await store.appendTraceChunk(11, "client-11", {
    chunk_index: 2,
    payload: {},
  });
  await store.appendTraceChunk(11, "client-11", {
    chunk_index: 0,
    payload: {},
  });
  await store.finalizeServerCompletion(11, "hash-11", "client-11");

  assert.deepEqual(
    (await traceChunks(store, 11)).map((chunk) => [
      chunk.session_id,
      chunk.client_session_id,
      chunk.chunk_index,
    ]),
    [
      [11, "client-11", 0],
      [11, "client-11", 2],
    ],
  );
  assert.deepEqual(await store.listReadyTraceUploads(), [
    { session_id: 11, client_session_id: "client-11" },
  ]);

  await store.deleteTraceChunks(11, [0]);
  assert.deepEqual(
    (await traceChunks(store, 11)).map((chunk) => chunk.chunk_index),
    [2],
  );
});

test("version 2 purges every version 1 store before recreating session schema", async () => {
  const v1 = [
    ["completion_drafts", { keyPath: "client_session_id" }],
    ["pose_trace_chunks", { keyPath: ["client_session_id", "chunk_index"] }],
    ["trace_uploads", { keyPath: "client_session_id" }],
  ];
  const fake = fakeIndexedDbHarness({ oldVersion: 1, initialSchema: v1 });

  await openSessionStore(fake.indexedDB);

  assert.deepEqual(fake.deleted, [
    "completion_drafts",
    "pose_trace_chunks",
    "trace_uploads",
  ]);
  assert.deepEqual(
    [...fake.schema],
    [
      ["completion_drafts", { keyPath: ["session_id", "content_hash"] }],
      ["pose_trace_chunks", { keyPath: ["session_id", "chunk_index"] }],
      ["trace_uploads", { keyPath: "session_id" }],
      ["trace_next_indexes", { keyPath: "session_id" }],
    ],
  );
});

test("a fresh version 2 database creates the session schema", async () => {
  const fake = fakeIndexedDbHarness();
  await openSessionStore(fake.indexedDB);

  assert.deepEqual(fake.deleted, []);
  assert.deepEqual(
    [...fake.schema],
    [
      ["completion_drafts", { keyPath: ["session_id", "content_hash"] }],
      ["pose_trace_chunks", { keyPath: ["session_id", "chunk_index"] }],
      ["trace_uploads", { keyPath: "session_id" }],
      ["trace_next_indexes", { keyPath: "session_id" }],
    ],
  );
});

test("openSessionStore rejects when IndexedDB is unavailable", async () => {
  await assert.rejects(
    openSessionStore(undefined),
    new Error("IndexedDB is unavailable"),
  );
});

test("a blocked version upgrade rejects deterministically and closes a later success", async () => {
  let request;
  let closeCalls = 0;
  const database = { close: () => (closeCalls += 1) };
  const indexedDB = {
    open() {
      request = { result: database, error: null };
      queueMicrotask(() => request.onblocked?.());
      return request;
    },
  };

  await assert.rejects(
    openSessionStore(indexedDB),
    /Close other Burpee Trainer tabs and retry/,
  );

  request.onsuccess();
  assert.equal(closeCalls, 1);
});

test("server completion finalization atomically publishes the exact marker and deletes only the exact draft", async () => {
  const fake = statefulIndexedDbHarness();
  fake.seed("completion_drafts", {
    session_id: 41,
    content_hash: "hash-1",
    client_session_id: "client-41",
  });
  fake.seed("completion_drafts", {
    session_id: 41,
    content_hash: "other-hash",
    client_session_id: "client-41",
  });
  fake.seed("completion_drafts", {
    session_id: 42,
    content_hash: "hash-1",
    client_session_id: "client-42",
  });
  fake.seed("pose_trace_chunks", {
    session_id: 41,
    client_session_id: "client-41",
    chunk_index: 0,
  });
  fake.seed("pose_trace_chunks", {
    session_id: 42,
    client_session_id: "client-42",
    chunk_index: 0,
  });
  const store = await openSessionStore(fake.indexedDB);

  assert.deepEqual(
    await store.finalizeServerCompletion(41, "hash-1", "client-41"),
    { traceReady: true },
  );
  assert.deepEqual(fake.values("completion_drafts"), [
    {
      session_id: 41,
      content_hash: "other-hash",
      client_session_id: "client-41",
    },
    {
      session_id: 42,
      content_hash: "hash-1",
      client_session_id: "client-42",
    },
  ]);
  assert.deepEqual(fake.values("trace_uploads"), [
    { session_id: 41, client_session_id: "client-41", expected_chunk_count: 1 },
  ]);
  assert.deepEqual(
    fake
      .values("pose_trace_chunks")
      .map((chunk) => [chunk.session_id, chunk.chunk_index]),
    [
      [41, 0],
      [42, 0],
    ],
  );
});

test("final acknowledgement atomically deletes exactly accepted chunks and its marker", async () => {
  const fake = statefulIndexedDbHarness();
  for (const value of [
    { session_id: 41, client_session_id: "client-41", chunk_index: 0 },
    { session_id: 41, client_session_id: "client-41", chunk_index: 1 },
    { session_id: 41, client_session_id: "client-41", chunk_index: 2 },
    { session_id: 42, client_session_id: "client-42", chunk_index: 0 },
  ]) {
    fake.seed("pose_trace_chunks", value);
  }
  fake.seed("trace_uploads", {
    session_id: 41,
    client_session_id: "client-41",
  });
  fake.seed("trace_uploads", {
    session_id: 42,
    client_session_id: "client-42",
  });
  const store = await openSessionStore(fake.indexedDB);

  await store.settleAcknowledgedFinalUpload(41, [0, 2]);

  assert.deepEqual(
    fake
      .values("pose_trace_chunks")
      .map((chunk) => [chunk.session_id, chunk.chunk_index]),
    [
      [41, 1],
      [42, 0],
    ],
  );
  assert.deepEqual(fake.values("trace_uploads"), [
    { session_id: 42, client_session_id: "client-42" },
  ]);
});

test("aborted final acknowledgement leaves chunks and marker retryable together", async () => {
  const fake = statefulIndexedDbHarness({
    failDeleteKey: "trace_uploads:41",
  });
  for (const chunkIndex of [0, 1]) {
    fake.seed("pose_trace_chunks", {
      session_id: 41,
      client_session_id: "client-41",
      chunk_index: chunkIndex,
    });
  }
  fake.seed("trace_uploads", {
    session_id: 41,
    client_session_id: "client-41",
  });
  const store = await openSessionStore(fake.indexedDB);

  await assert.rejects(
    store.settleAcknowledgedFinalUpload(41, [0, 1]),
    /forced transaction abort/,
  );
  assert.deepEqual(
    fake.values("pose_trace_chunks").map((chunk) => chunk.chunk_index),
    [0, 1],
  );
  assert.deepEqual(fake.values("trace_uploads"), [
    { session_id: 41, client_session_id: "client-41" },
  ]);

  await store.settleAcknowledgedFinalUpload(41, [0, 1]);
  assert.deepEqual(fake.values("pose_trace_chunks"), []);
  assert.deepEqual(fake.values("trace_uploads"), []);
});

test("an aborted server completion finalization commits neither marker nor draft deletion", async () => {
  const draftKey = JSON.stringify([41, "hash-1"]);
  const fake = statefulIndexedDbHarness({
    failDeleteKey: `completion_drafts:${draftKey}`,
  });
  fake.seed("completion_drafts", {
    session_id: 41,
    content_hash: "hash-1",
    client_session_id: "client-41",
  });
  fake.seed("pose_trace_chunks", {
    session_id: 41,
    client_session_id: "client-41",
    chunk_index: 0,
  });
  const store = await openSessionStore(fake.indexedDB);

  await assert.rejects(
    store.finalizeServerCompletion(41, "hash-1", "client-41"),
    /forced transaction abort/,
  );
  assert.deepEqual(fake.values("completion_drafts"), [
    {
      session_id: 41,
      content_hash: "hash-1",
      client_session_id: "client-41",
    },
  ]);
  assert.deepEqual(fake.values("trace_uploads"), []);
  assert.equal(fake.values("pose_trace_chunks").length, 1);
});

test("a blocked database upgrade rejects instead of hanging forever", async () => {
  // Another tab holding the old version blocks the upgrade. IndexedDB fires
  // onblocked and then nothing else, so without a handler the open promise
  // never settles and every awaiting caller stalls.
  const indexedDB = {
    open() {
      const request = { result: null, error: null };
      queueMicrotask(() => request.onblocked?.({}));
      return request;
    },
  };

  await assert.rejects(
    Promise.race([
      openSessionStore(indexedDB),
      new Promise((_resolve, reject) =>
        setTimeout(() => reject(new Error("timed out: open never settled")), 50),
      ),
    ]),
    /blocked/i,
  );
});

test("a trace batch reads only its session and stops with one-chunk lookahead", async () => {
  const fake = statefulIndexedDbHarness();
  for (const [sessionId, index] of [[42, 0], [41, 2], [41, 0], [41, 3], [41, 1]]) {
    fake.seed("pose_trace_chunks", { session_id: sessionId, chunk_index: index, payload: { frame: index } });
  }
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  const selected = [];
  const result = await store.readTraceChunkBatch(41, (chunk) => {
    if (selected.length === 2) return false;
    selected.push(chunk.chunk_index);
    return true;
  });
  assert.deepEqual(selected, [0, 1]);
  assert.deepEqual(result, { hasMore: true });
  assert.equal(fake.metrics.cursorValues, 3);
  assert.equal(fake.metrics.traceGetAll, 0);
  assert.equal(fake.values("pose_trace_chunks").length, 5);
});

test("a final batch and an empty session report no further chunks", async () => {
  const fake = statefulIndexedDbHarness();
  fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: 5, payload: {} });
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  const selected = [];
  assert.deepEqual(await store.readTraceChunkBatch(41, (chunk) => {
    selected.push(chunk.chunk_index); return true;
  }), { hasMore: false });
  assert.deepEqual(selected, [5]);
  assert.deepEqual(await store.readTraceChunkBatch(42, () => assert.fail("another session leaked")), { hasMore: false });
});

test("acknowledged chunk deletion uses exact keys without reading payloads", async () => {
  const fake = statefulIndexedDbHarness();
  for (const [sessionId, index] of [[41, 0], [41, 1], [41, 2], [42, 0]]) {
    fake.seed("pose_trace_chunks", { session_id: sessionId, chunk_index: index, payload: {} });
  }
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  await store.deleteTraceChunks(41, [0, 2, 2]);
  assert.deepEqual(fake.values("pose_trace_chunks").map((chunk) => [chunk.session_id, chunk.chunk_index]), [[41, 1], [42, 0]]);
  assert.equal(fake.metrics.traceGetAll, 0);
  assert.equal(fake.metrics.cursorValues, 0);
});

test("a batch predicate failure rejects instead of leaving a stalled cursor", async () => {
  const fake = statefulIndexedDbHarness();
  fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: 0, payload: {} });
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  await assert.rejects(store.readTraceChunkBatch(41, () => { throw new Error("forced byte predicate failure"); }), /forced byte predicate failure/);
  assert.equal(fake.values("pose_trace_chunks").length, 1);
});

test("aborted acknowledgement deletion preserves every chunk for retry", async () => {
  const fake = statefulIndexedDbHarness({ failDeleteKey: "pose_trace_chunks:[41,1]" });
  for (const index of [0, 1]) fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: index, payload: {} });
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  await assert.rejects(store.deleteTraceChunks(41, [0, 1]), /forced transaction abort/);
  assert.deepEqual(fake.values("pose_trace_chunks").map((chunk) => chunk.chunk_index), [0, 1]);
  await store.deleteTraceChunks(41, [0, 1]);
  assert.deepEqual(fake.values("pose_trace_chunks"), []);
  assert.equal(fake.metrics.traceGetAll, 0);
});

test("discard removes the exact session range without loading pose payloads", async () => {
  const fake = statefulIndexedDbHarness();
  for (const sessionId of [41, 42]) {
    fake.seed("completion_drafts", { session_id: sessionId, content_hash: "hash" });
    fake.seed("pose_trace_chunks", { session_id: sessionId, chunk_index: 0, payload: {} });
    fake.seed("trace_uploads", { session_id: sessionId });
  }
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  await store.discardSession(41, "hash");
  for (const name of ["completion_drafts", "pose_trace_chunks", "trace_uploads"]) {
    assert.deepEqual(fake.values(name).map((value) => value.session_id), [42]);
  }
  assert.equal(fake.metrics.traceGetAll, 0);
  assert.equal(fake.metrics.cursorValues, 0);
});

test("a trace the server no longer has is removed with its upload, and nothing else", async () => {
  const fake = statefulIndexedDbHarness();
  for (const sessionId of [41, 42]) {
    fake.seed("completion_drafts", { session_id: sessionId, content_hash: "hash" });
    fake.seed("pose_trace_chunks", { session_id: sessionId, chunk_index: 0, payload: {} });
    fake.seed("trace_uploads", { session_id: sessionId });
  }
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  await store.deleteTrace(41);
  for (const name of ["pose_trace_chunks", "trace_uploads"]) {
    assert.deepEqual(fake.values(name).map((value) => value.session_id), [42]);
  }
  assert.deepEqual(fake.values("completion_drafts").map((value) => value.session_id), [41, 42]);
});

test("a discarded session leaves no draft, trace, or upload behind, and touches no other", async () => {
  const store = createSessionStore(memoryEngine());
  for (const id of [11, 12]) {
    await store.saveDraft({ session_id: id, content_hash: `hash-${id}`, client_session_id: "c" });
    await store.appendTraceChunk(id, "c", { chunk_index: 0, payload: {} });
    await store.appendTraceChunk(id, "c", { chunk_index: 1, payload: {} });
    await store.finalizeServerCompletion(id, "unrelated-hash", "c");
  }

  await store.discardSession(11, "hash-11");

  assert.equal(await store.loadDraft({ sessionId: 11, contentHash: "hash-11" }), null);
  assert.deepEqual(await traceChunks(store, 11), []);
  assert.notEqual(await store.loadDraft({ sessionId: 12, contentHash: "hash-12" }), null);
  assert.equal((await traceChunks(store, 12)).length, 2);
  assert.deepEqual(
    (await store.listReadyTraceUploads()).map((upload) => upload.session_id),
    [12],
  );
});

test("new capture attempts append after retained chunks and retry idempotently", async () => {
  const fake = statefulIndexedDbHarness();
  fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: 0, payload: { samples: [{ tMs: 10 }] } });
  fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: 1, payload: { samples: [{ tMs: 20 }] } });
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  const first = { chunk_index: 0, payload: { samples: [{ tMs: 5 }] } };
  await store.appendTraceChunk(41, "client", first, "new-capture");
  await store.appendTraceChunk(41, "client", first, "new-capture");
  await store.appendTraceChunk(41, "client", { ...first, chunk_index: 1 }, "new-capture");
  const rows = await traceChunks(store, 41);
  assert.deepEqual(rows.map(c => c.chunk_index), [0, 1, 2, 3]);
  assert.equal(rows[0].payload.samples[0].tMs, 10);
  assert.equal(rows[1].payload.samples[0].tMs, 20);
  assert.equal(rows[2].payload.capture_id, "new-capture");
  assert.equal(rows[2].payload.samples[0].tMs, 5);
  assert.equal(fake.metrics.traceGetAll, 0);
});

test("finalization retains an expected count even if the local chunk sequence has gaps", async () => {
  const fake = statefulIndexedDbHarness();
  fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: 0 });
  fake.seed("pose_trace_chunks", { session_id: 41, chunk_index: 2 });
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  await store.finalizeServerCompletion(41, "hash", "client");
  assert.equal(fake.values("trace_uploads")[0].expected_chunk_count, 3);
});

test("chunks saved for a session that was never queued are listed for upload once", async () => {
  const fake = statefulIndexedDbHarness();
  fake.seed("trace_uploads", { session_id: 41, client_session_id: "client-41", expected_chunk_count: 2 });
  for (const [sessionId, index] of [[41, 0], [41, 1], [57, 0], [57, 1], [57, 2], [60, 4]]) {
    fake.seed("pose_trace_chunks", {
      session_id: sessionId, client_session_id: `client-${sessionId}`, chunk_index: index, payload: {},
    });
  }
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  assert.deepEqual(await store.listReadyTraceUploads(), [
    { session_id: 41, client_session_id: "client-41", expected_chunk_count: 2 },
    { session_id: 57, client_session_id: "client-57" },
    { session_id: 60, client_session_id: "client-60" },
  ]);
  // One chunk read per unqueued session, not the whole trace.
  assert.equal(fake.metrics.gets, 2);
  assert.equal(fake.metrics.cursorValues, 0);
});

test("a database with the older client-ID key paths lists its traces by client ID", async () => {
  const fake = statefulIndexedDbHarness();
  // Same version, key paths from before server session IDs: the chunk key is its client ID.
  for (const index of [0, 1]) {
    fake.seed("pose_trace_chunks", {
      session_id: "client-57", client_session_id: "client-57", chunk_index: index, payload: {},
    });
  }
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  assert.deepEqual(await store.listReadyTraceUploads(), [
    { session_id: "client-57", client_session_id: "client-57" },
  ]);
  assert.deepEqual((await traceChunks(store, "client-57")).map((chunk) => chunk.chunk_index), [0, 1]);
});

// An IndexedDB that runs one version upgrade over existing stores and records.
function upgradeHarness({ oldVersion, stores }) {
  const schema = new Map(
    stores.map(([name, keyPath, records]) => [name, { keyPath, records: [...records] }]),
  );
  const keyOf = (store, record, index) =>
    store.keyPath === undefined ? index : JSON.stringify([store.keyPath].flat().map((field) => record[field]));
  const request = { error: null };
  const later = (callback) => queueMicrotask(callback);
  const transaction = {
    objectStore(name) {
      const store = schema.get(name);
      assert.ok(store, `missing store ${name}`);
      return {
        keyPath: store.keyPath,
        put(record) { store.records.push(structuredClone(record)); },
        openCursor() {
          const records = [...store.records];
          let index = 0;
          const cursorRequest = {};
          const step = () => later(() => {
            cursorRequest.result = index < records.length
              ? { value: structuredClone(records[index]), continue() { index += 1; step(); } }
              : null;
            cursorRequest.onsuccess?.();
          });
          step();
          return cursorRequest;
        },
      };
    },
  };
  const database = {
    objectStoreNames: { contains: (name) => schema.has(name) },
    createObjectStore(name, options = {}) {
      schema.set(name, { keyPath: options.keyPath, records: [] });
      return transaction.objectStore(name);
    },
    deleteObjectStore(name) { schema.delete(name); },
    // The upgraded store opens normally afterwards; these tests read the schema.
    transaction() { throw new Error("upgrade tests read the schema directly"); },
  };
  request.result = database;
  request.transaction = transaction;
  let settled = 0;
  return {
    indexedDB: {
      open() {
        later(() => {
          request.onupgradeneeded?.({ oldVersion });
          // Let every cursor step finish before the upgrade commits.
          const finish = () => (settled++ < 200 ? later(finish) : request.onsuccess?.());
          finish();
        });
        return request;
      },
    },
    stores: () =>
      new Map([...schema].map(([name, store]) => [
        name,
        {
          keyPath: store.keyPath,
          keys: store.records.map((record, index) => keyOf(store, record, index)).sort(),
        },
      ])),
  };
}

test("a version 2 database with the older client-ID key paths keeps every record, rekeyed", async () => {
  const fake = upgradeHarness({
    oldVersion: 2,
    stores: [
      ["completion_drafts", "client_session_id", [
        { session_id: 57, content_hash: "hash-57", client_session_id: "client-57" },
        // An older draft with no content hash can never be resumed.
        { client_session_id: "client-12" },
      ]],
      ["pose_trace_chunks", ["client_session_id", "chunk_index"], [
        { session_id: 57, client_session_id: "client-57", chunk_index: 0, payload: {} },
        { session_id: 57, client_session_id: "client-57", chunk_index: 1, payload: {} },
        // Recorded before server session IDs: only the client ID is known.
        { client_session_id: "client-12", chunk_index: 0, payload: {} },
      ]],
      ["trace_uploads", "client_session_id", [
        { session_id: 57, client_session_id: "client-57", expected_chunk_count: 2 },
      ]],
    ],
  });

  await openSessionStore(fake.indexedDB, keyRanges);

  assert.deepEqual(fake.stores(), new Map([
    ["completion_drafts", { keyPath: ["session_id", "content_hash"], keys: ['[57,"hash-57"]'] }],
    ["pose_trace_chunks", {
      keyPath: ["session_id", "chunk_index"],
      keys: ['["client-12",0]', "[57,0]", "[57,1]"],
    }],
    ["trace_uploads", { keyPath: "session_id", keys: ["[57]"] }],
    ["trace_next_indexes", { keyPath: "session_id", keys: [] }],
  ]));
});

test("a version 2 database already on the current key paths is left as it is", async () => {
  const chunk = { session_id: 57, client_session_id: "client-57", chunk_index: 0, payload: {} };
  const fake = upgradeHarness({
    oldVersion: 2,
    stores: [
      ["completion_drafts", ["session_id", "content_hash"], []],
      ["pose_trace_chunks", ["session_id", "chunk_index"], [chunk]],
      ["trace_uploads", "session_id", []],
    ],
  });

  await openSessionStore(fake.indexedDB, keyRanges);

  assert.deepEqual([...fake.stores().keys()], ["completion_drafts", "pose_trace_chunks", "trace_uploads", "trace_next_indexes"]);
  assert.deepEqual(fake.stores().get("pose_trace_chunks").keys, ["[57,0]"]);
});

// The uploader deletes chunks the server has; a workout left for Home and resumed records
// under a new capture. Its chunks must not take the indexes the server already holds: there
// the first copy of an index wins, and the resend is acknowledged and dropped.
test("a capture that starts after earlier chunks were uploaded does not reuse their indexes", async () => {
  const fake = statefulIndexedDbHarness();
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  const frame = (tMs) => ({ chunk_index: 0, payload: { samples: [{ tMs }] } });
  await store.appendTraceChunk(41, "client", frame(10), "first-capture");
  await store.appendTraceChunk(41, "client", { ...frame(20), chunk_index: 1 }, "first-capture");
  await store.deleteTraceChunks(41, [0, 1]);

  await store.appendTraceChunk(41, "client", frame(30), "second-capture");

  assert.deepEqual((await traceChunks(store, 41)).map((c) => c.chunk_index), [2]);
});

// The usual way there: Home uploads everything a started workout has, as its final batch.
test("a workout not saved yet keeps its next index when its chunks are all uploaded", async () => {
  const fake = statefulIndexedDbHarness();
  const store = await openSessionStore(fake.indexedDB, keyRanges);
  const frame = (index) => ({ chunk_index: index, payload: { samples: [{ tMs: index }] } });
  await store.appendTraceChunk(41, "client", frame(0), "first-capture");
  await store.appendTraceChunk(41, "client", frame(1), "first-capture");
  await store.settleAcknowledgedFinalUpload(41, [0, 1]);

  await store.appendTraceChunk(41, "client", frame(0), "second-capture");

  assert.deepEqual((await traceChunks(store, 41)).map((c) => c.chunk_index), [2]);
});
