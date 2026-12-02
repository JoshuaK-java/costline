import tsconfigPaths from "vite-tsconfig-paths";
import { defineConfig } from "vitest/config";

export default defineConfig({
  // Resolves the `@/*` import alias from tsconfig.json, same as Next.js.
  plugins: [tsconfigPaths()],
  test: {
    // jsdom gives tests a browser-like `document` for React Testing Library.
    environment: "jsdom",
    include: ["**/*.test.{ts,tsx}"],
    exclude: ["node_modules/**", ".next/**", "supabase/**"],
  },
});
