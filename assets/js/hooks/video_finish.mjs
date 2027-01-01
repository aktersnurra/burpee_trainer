// A video's finish screen, kept on this device. The LiveView holds the finish screen, and a
// dropped connection or a closed page takes it away: this copy goes with every join
// (`app_bootstrap.js`), so the server opens it again as it was (`BurpeeTrainerWeb.VideoFinish`).
// The hook writes it as the video ends, connected or not; the server then sends each change.

const KEY = "burpee_video_finish";
const ONE_DAY_MS = 24 * 60 * 60 * 1_000;

function defaultStorage() {
  try {
    return globalThis.localStorage;
  } catch {
    return undefined;
  }
}

export function readVideoFinish(storage = defaultStorage(), now = Date.now()) {
  try {
    const kept = JSON.parse(storage?.getItem(KEY) ?? "null");
    if (!kept) return null;
    if (now - kept.at < ONE_DAY_MS) return kept.finish;
    storage.removeItem(KEY);
  } catch {
    // Unreadable is the same as none.
  }
  return null;
}

export function writeVideoFinish(finish, storage = defaultStorage(), now = Date.now()) {
  try {
    storage?.setItem(KEY, JSON.stringify({ at: now, finish }));
  } catch {
    // The finish screen then lasts as long as its connection.
  }
}
