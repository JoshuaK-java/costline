/**
 * Turns an untrusted `next` value (from a query string) into a path on this site, so a sign-in
 * link can never send the user to another website (open redirect). Anything that isn't a plain
 * relative path falls back to `/`.
 *
 * Allowed: `/`, `/receipts?project=1`, `/settings#members`.
 * Refused: `https://evil.example`, `//evil.example`, `/\evil.example`, `javascript:…`, `receipts`.
 */
export function safeNextPath(next: string | null | undefined, fallback = "/"): string {
  if (!next) return fallback;

  // Must be a path on this site: one leading slash, not `//host` or `/\host` (browsers treat both
  // as "another site"), and no control characters that browsers silently strip.
  if (!next.startsWith("/") || next.startsWith("//") || next.startsWith("/\\")) return fallback;
  if (/[\u0000-\u001F\u007F]/.test(next)) return fallback;

  // Resolve against a placeholder origin: if the result leaves it, the value wasn't a plain path.
  const base = "http://costline.invalid";
  let url: URL;
  try {
    url = new URL(next, base);
  } catch {
    return fallback;
  }
  if (url.origin !== base) return fallback;

  return `${url.pathname}${url.search}${url.hash}`;
}
