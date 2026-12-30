import { isTesting } from "discourse/lib/environment";

// What someone had entered in a revision window that closed before it was
// sent. A press beside the window, Escape, a swipe down and Back all close
// it, so the work waits here until the window opens again. Loading the page
// again clears it.
const unsent = new Map();

// How long a window can't be closed while it sends. That covers an ordinary
// save, so nobody starts a second try meanwhile. On a line that hangs, the way
// out comes back.
export const HOLD_MS = isTesting() ? 500 : 10000;

// Work belongs to a topic, a kind of revision and the versions that the topic
// had when the window opened. Once a revision is sent or replaced, work that
// started from the version before it no longer fits.
export function unsentRevisionKey(topic, mode) {
  return JSON.stringify([
    topic.id,
    mode,
    topic.revised_critique_image_revision_count ?? 0,
    topic.revised_critique_image?.updated_at,
    topic.project_revision_count ?? 0,
    topic.project_revision_editor,
    topic.npn_project_images?.hang,
  ]);
}

export function keepUnsentRevision(key, work) {
  unsent.set(key, work);
}

// Takes the work out: the window that opens with it now holds it.
export function takeUnsentRevision(key) {
  const work = unsent.get(key);
  unsent.delete(key);
  return work;
}
