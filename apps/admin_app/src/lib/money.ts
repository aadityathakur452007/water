/**
 * Money formatting: the wire carries integer paise; the server is the only
 * money computer — these helpers only format (ported logic from
 * apps/admin_app/src/lib/format.ts, adapted to rupee display).
 */

export function rupees(paise: number | null | undefined): string {
  const value = (paise ?? 0) / 100;
  return `₹${value.toLocaleString("en-IN", { maximumFractionDigits: 2 })}`;
}

/**
 * Parse a rupee string (`"28"`, `"28.50"`, optional leading `-` when allowed)
 * into exact integer paise without float precision drift. Empty string → 0
 * when allowEmpty is true, otherwise null. Invalid input → null.
 */
export function parseRupeesToPaise(
  raw: string,
  opts: { allowNegative?: boolean; allowEmpty?: boolean } = {},
): number | null {
  const s = raw.trim();
  if (!s) return opts.allowEmpty ? 0 : null;
  const pattern = opts.allowNegative ? /^-?\d+(?:\.\d{0,2})?$/ : /^\d+(?:\.\d{0,2})?$/;
  if (!pattern.test(s)) return null;
  const neg = s.startsWith("-");
  const unsigned = neg ? s.slice(1) : s;
  const dot = unsigned.indexOf(".");
  const whole = Number(dot === -1 ? unsigned : unsigned.slice(0, dot) || "0");
  const fracStr = dot === -1 ? "" : unsigned.slice(dot + 1).padEnd(2, "0");
  const frac = fracStr ? Number(fracStr) : 0;
  const paise = whole * 100 + frac;
  return neg ? -paise : paise;
}

export function sanitizeDecimalInput(raw: string): string {
  const cleaned = raw.replace(/[^0-9.]/g, "");
  const dot = cleaned.indexOf(".");
  if (dot === -1) return cleaned;
  return `${cleaned.slice(0, dot + 1)}${cleaned
    .slice(dot + 1)
    .replace(/\./g, "")
    .slice(0, 2)}`;
}

export function num(value: number | null | undefined): string {
  return (value ?? 0).toLocaleString("en-IN");
}

export function pct(value: number | null | undefined): string {
  if (value == null) return "—";
  return `${Math.round(value)}%`;
}

export function dateTime(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleString("en-IN", {
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
    hour12: true,
  });
}

export function phoneMasked(phone: string | null | undefined): string {
  if (!phone) return "—";
  const digits = phone.replace(/\D/g, "");
  const last10 = digits.slice(-10);
  if (last10.length !== 10) return phone;
  return `+91 ••••• ${last10.slice(-5)}`;
}
