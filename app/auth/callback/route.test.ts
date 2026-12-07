// @vitest-environment node
import { NextRequest } from "next/server";
import { beforeEach, describe, expect, it, vi } from "vitest";

const exchangeCodeForSession = vi.fn();

vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({ auth: { exchangeCodeForSession } }),
}));

const { GET } = await import("@/app/auth/callback/route");

const call = (query: string) =>
  GET(new NextRequest(`http://localhost:3000/auth/callback?${query}`));

describe("GET /auth/callback", () => {
  beforeEach(() => {
    exchangeCodeForSession.mockReset();
    exchangeCodeForSession.mockResolvedValue({ error: null });
  });

  it("creates the session and goes to next", async () => {
    const res = await call("code=sample-code&next=/receipts");
    expect(exchangeCodeForSession).toHaveBeenCalledWith("sample-code");
    expect(res.headers.get("location")).toBe("http://localhost:3000/receipts");
  });

  it("goes to / when next is missing", async () => {
    const res = await call("code=sample-code");
    expect(res.headers.get("location")).toBe("http://localhost:3000/");
  });

  it("never redirects to another site", async () => {
    const res = await call("code=sample-code&next=https://evil.example");
    expect(res.headers.get("location")).toBe("http://localhost:3000/");
  });

  it("sends a failed exchange back to sign-in", async () => {
    exchangeCodeForSession.mockResolvedValue({ error: new Error("invalid code") });
    const res = await call("code=bad-code&next=/receipts");
    expect(res.headers.get("location")).toBe("http://localhost:3000/sign-in?error=callback");
  });

  it("sends a request without a code back to sign-in", async () => {
    const res = await call("next=/receipts");
    expect(exchangeCodeForSession).not.toHaveBeenCalled();
    expect(res.headers.get("location")).toBe("http://localhost:3000/sign-in?error=callback");
  });
});
