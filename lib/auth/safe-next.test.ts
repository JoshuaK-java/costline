import { describe, expect, it } from "vitest";

import { safeNextPath } from "@/lib/auth/safe-next";

describe("safeNextPath", () => {
  it.each([
    ["/", "/"],
    ["/receipts", "/receipts"],
    ["/receipts?project=1&sort=date", "/receipts?project=1&sort=date"],
    ["/settings#members", "/settings#members"],
  ])("keeps the relative path %s", (input, expected) => {
    expect(safeNextPath(input)).toBe(expected);
  });

  it.each([
    [null],
    [undefined],
    [""],
    ["https://evil.example"],
    ["http://evil.example/receipts"],
    ["//evil.example"],
    ["/\\evil.example"],
    ["javascript:alert(1)"],
    ["receipts"],
    ["/\t/evil.example"],
    ["/\n/evil.example"],
  ])("falls back to / for %j", (input) => {
    expect(safeNextPath(input)).toBe("/");
  });

  it("uses the given fallback", () => {
    expect(safeNextPath("https://evil.example", "/receipts")).toBe("/receipts");
  });
});
