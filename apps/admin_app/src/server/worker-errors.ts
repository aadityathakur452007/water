export type JsonObject = string | number | boolean | null | JsonObject[] | { [key: string]: JsonObject };

export type WorkerEnvelope = {
  data?: JsonObject[];
  next_cursor?: string;
  [key: string]: JsonObject | string | undefined;
};

export class WorkerApiError extends Error {
  status: number;
  code: string;
  traceId: string;
  userMessage: string;

  constructor(status: number, code: string, message: string, traceId = "") {
    super(`[SH:${status}:${code}] ${message}`);
    this.name = "WorkerApiError";
    this.status = status;
    this.code = code;
    this.traceId = traceId;
    this.userMessage = message;
  }
}

export type ParsedWorkerError = {
  status: number;
  code: string;
  message: string;
};

const TAGGED_ERR_RE = /^\[SH:(\d+):([A-Za-z0-9_]+)\]\s*(.*)$/s;

/**
 * Extracts status/code/message across TanStack Start RPC boundaries where
 * Error subclasses lose prototype & custom fields during serialization.
 */
export function parseWorkerApiError(err: unknown): ParsedWorkerError | null {
  if (err instanceof WorkerApiError) {
    return { status: err.status, code: err.code, message: err.userMessage };
  }
  if (err instanceof Error) {
    const match = TAGGED_ERR_RE.exec(err.message);
    if (match) {
      return {
        status: Number(match[1]),
        code: match[2],
        message: match[3] || "Request failed.",
      };
    }
  }
  return null;
}

export type RoleLoginResult = { ok: true; role: string } | { ok: false; status: number; code: string; message: string };
