// Where a running workout is, kept on the phone as it runs: a phone that closes the page
// (sleep, memory, a call) picks the workout up there. localStorage, because its write is done
// when the call returns; a page being closed does not wait for IndexedDB. One workout runs at
// a time, so one slot. Storage that is missing or refused only loses the pick-up.

const KEY = "burpee_session_progress";

function defaultStorage() {
  try {
    return globalThis.localStorage;
  } catch {
    return undefined;
  }
}

const seconds = (value) => typeof value === "number" && Number.isFinite(value) && value >= 0;

function usable(progress) {
  return (
    seconds(progress?.elapsed_sec) &&
    progress.elapsed_sec > 0 &&
    Array.isArray(progress.timeline) &&
    progress.timeline.some((event) => event?.kind === "work") &&
    // Null without the camera, or once it stopped counting.
    (progress.cadence_ms === null ||
      (Array.isArray(progress.cadence_ms) && progress.cadence_ms.every(seconds)))
  );
}

export function saveProgress(progress, storage = defaultStorage()) {
  try {
    storage?.setItem(KEY, JSON.stringify(progress));
  } catch {
    // The workout runs on; it just cannot be picked up.
  }
}

export function loadProgress({ sessionId, contentHash }, storage = defaultStorage()) {
  try {
    const progress = JSON.parse(storage?.getItem(KEY) ?? "null");
    const same = progress?.session_id === sessionId && progress.content_hash === contentHash;
    return same && usable(progress) ? progress : null;
  } catch {
    return null;
  }
}

export function clearProgress(sessionId, storage = defaultStorage()) {
  try {
    if (JSON.parse(storage?.getItem(KEY) ?? "null")?.session_id === sessionId) {
      storage.removeItem(KEY);
    }
  } catch {
    // Left behind, it matches no other session.
  }
}
