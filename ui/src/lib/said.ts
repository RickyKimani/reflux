// A run's messages in the units shown (M16's D16). Its report is the command line's
// own, in SI, so beside it the service sends `said`: each message with an amount in
// it, as the report has it, and as it's to be shown (docs/service.md).

/** Puts a run's messages in the units shown, in its own report. Any other answer is as it was. */
export function inUnits<T>(answer: T): T {
  const { report, said } = (answer ?? {}) as { report?: unknown; said?: unknown };
  if (typeof said !== 'object' || said === null) return answer;
  const as = new Map(Object.entries(said as Record<string, string>));
  const put = (v: unknown): unknown => {
    if (typeof v === 'string') return as.get(v) ?? v;
    // An array's places are its keys, and a number has none.
    const o = (v ?? {}) as Record<string, unknown>;
    for (const k of Object.keys(o)) o[k] = put(o[k]);
    return v;
  };
  put(report);
  return answer;
}
