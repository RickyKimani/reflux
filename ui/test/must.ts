/** A value a test knows is there: missing, the test fails saying so. */
export function must<T>(x: T | null | undefined): T {
  if (x === null || x === undefined) throw new Error('a value the test needs is missing');
  return x;
}
