// Where the pointer was last seen to move. A list that opens under a pointer
// lying still, or whose rows change under it as a name is typed, is told by
// the browser that the pointer entered a row; nobody pointed at it, and the
// keyboard's choice must stand. App.svelte tells `pointer` of every move,
// once what the move was on has asked.

/** A pointer event's place. */
export interface Place {
  clientX: number;
  clientY: number;
}

export class Pointer {
  private last: Place | null = null;
  /** The pointer moved to here. */
  saw(e: Place): void {
    this.last = { clientX: e.clientX, clientY: e.clientY };
  }
  /**
   * Whether an event that entered something came of a move: from elsewhere
   * than where the pointer was last seen. A screen's pixel may be a part of
   * the page's. Never seen at all, it hasn't moved.
   */
  moved(e: Place): boolean {
    const l = this.last;
    return l !== null && Math.max(Math.abs(e.clientX - l.clientX), Math.abs(e.clientY - l.clientY)) > 0.5;
  }
}

/** The window's own. */
export const pointer = new Pointer();
