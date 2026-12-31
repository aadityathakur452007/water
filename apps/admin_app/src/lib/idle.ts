/**
 * Schedule low-priority work (telemetry, secondary prefetch, cache warmup)
 * during browser idle periods so scrolling and user input never stutter.
 */
export function scheduleIdleTask(task: () => void, timeoutMs = 1500): () => void {
  if (typeof window === "undefined") return () => undefined;
  const win = window as Window & {
    requestIdleCallback?: (cb: () => void, opts?: { timeout: number }) => number;
    cancelIdleCallback?: (id: number) => void;
  };
  if (typeof win.requestIdleCallback === "function") {
    const id = win.requestIdleCallback(task, { timeout: timeoutMs });
    return () => win.cancelIdleCallback?.(id);
  }
  const timer = window.setTimeout(task, 120);
  return () => window.clearTimeout(timer);
}
