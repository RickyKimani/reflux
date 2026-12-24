// Saving a file so that a crash can't lose it. Writing in place empties the
// file and then fills it, and what dies between the two leaves neither the
// old text nor the new. So the whole of the new is written to a file beside
// it, which then takes its name in one step; where it can't, the file is
// written in place while that one is kept, whole, until it's done.
//
// Nor can a power cut lose it. What a program writes is for some seconds in
// the system's memory alone, and a name can reach the disk before the bytes it
// names, so the disk is made to take the new file before anything is done to
// the old one.

/** What's at a path. Windows gives no mode or owner. */
export interface Look {
  /** A symbolic link: the file is elsewhere. */
  link: boolean;
  /** How many names the file has. */
  names: number | null;
  mode: number | null;
  uid: number | null;
  gid: number | null;
}

/** The file operations a save is made of, the shell's or Node's. */
export interface Files {
  /** What's at the path, a link not followed; null when nothing is. */
  look(path: string): Promise<Look | null>;
  /** Refuses, changing nothing, where the file can't be written. */
  writable(path: string): Promise<void>;
  /** A new file, refused where there's one already. */
  create(path: string, bytes: Uint8Array): Promise<void>;
  /** In place: emptied, then filled. */
  write(path: string, bytes: Uint8Array): Promise<void>;
  /** The disk itself has the file, and its name, once this is done. */
  flush(path: string): Promise<void>;
  /**
   * The file `spare` given what `look` can't tell of the one at `path`: its
   * Windows permissions. Refused where it can't be made the same.
   */
  liken(spare: string, path: string): Promise<void>;
  /** The new name's old file, if any, replaced in one step. */
  rename(from: string, to: string): Promise<void>;
  remove(path: string): Promise<void>;
}

/**
 * How long to wait, in ms, before each new try at taking the name: Windows
 * refuses it while anyone has either file open, as a virus scanner or a
 * folder's sync does for a moment after each is made.
 */
export const waits: readonly number[] = [10, 30, 100, 300];

const wait = (ms: number) => new Promise<void>((done) => setTimeout(done, ms));

const text = (e: unknown): string => (e instanceof Error ? e.message : String(e));

/** The file beside `path` that holds the new text until it's saved. */
export const spareOf = (path: string, key: string): string => `${path}.saving-${key}`;

/**
 * Whether the new file may take the old one's place: a link's target, a
 * file's other names, and a mode or an owner the new one doesn't have would
 * each be lost.
 */
const alike = (old: Look, spare: Look | null): boolean =>
  !old.link &&
  (old.names ?? 1) === 1 &&
  spare !== null &&
  old.mode === spare.mode &&
  old.uid === spare.uid &&
  old.gid === spare.gid;

/** Saves `bytes` as `path`. `key` names this save apart from any other's. */
export async function save(files: Files, path: string, bytes: Uint8Array, key: string, pause = wait): Promise<void> {
  const old = await files.look(path);
  // Read-only is refused as it is in place: taking its name would get past it.
  if (old) await files.writable(path);
  const spare = spareOf(path, key);
  const inPlace = async () => {
    await files.write(path, bytes);
    await files.flush(path);
  };
  try {
    await files.create(spare, bytes);
    await files.flush(spare);
  } catch (e) {
    // Made and not filled, or not on the disk: it's full, or failing, and the
    // file must be left alone.
    if (await files.look(spare)) {
      await files.remove(spare).catch(() => {});
      throw e;
    }
    // Not made: a folder that takes no new file, or a name too long.
    return inPlace();
  }
  const likened = async () =>
    alike(old as Look, await files.look(spare)) &&
    (await files.liken(spare, path).then(
      () => true,
      () => false,
    ));
  if (!old || (await likened())) {
    for (const ms of [0, ...waits]) {
      if (ms) await pause(ms);
      try {
        await files.rename(spare, path);
      } catch {
        // Held open by another program: once more, and then in place, which
        // may still do.
        continue;
      }
      // Its new name kept too. Refused, a power cut leaves the old text or the
      // new, each whole: the save is done.
      return files.flush(path).catch(() => {});
    }
  }
  try {
    await inPlace();
  } catch (e) {
    throw new Error(`${text(e)}. What was being saved is whole in ${spare}`, { cause: e });
  }
  await files.remove(spare).catch(() => {});
}
