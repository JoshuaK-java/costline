import { expect, test } from "vitest";

import { cn } from "@/lib/utils";

test("math", () => expect(1 + 1).toBe(2));

test("cn joins class names and skips falsy values", () => {
  expect(cn("a", false, "b")).toBe("a b");
});
