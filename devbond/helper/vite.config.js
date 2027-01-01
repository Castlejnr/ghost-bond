import { defineConfig } from "vite";
import { fileURLToPath } from "node:url";

// Built into relayer/bond/ so it ships on the relayer's Vercel project at /bond/.
export default defineConfig({
  base: "/bond/",
  resolve: { alias: { assert: fileURLToPath(new URL("./src/shims/assert.js", import.meta.url)) } },
  build: { outDir: "../../relayer/bond", emptyOutDir: true, target: "esnext", rollupOptions: { input: { main: "index.html", calls: "calls.html" } } },
  optimizeDeps: { exclude: ["@aztec/bb.js", "@noir-lang/noir_js", "@noir-lang/acvm_js", "@noirc_abi"], esbuildOptions: { target: "esnext" } },
  server: { fs: { allow: ["../.."] } },
  // cross-origin isolation lets bb.js prove with several threads
  preview: { headers: { "Cross-Origin-Opener-Policy": "same-origin", "Cross-Origin-Embedder-Policy": "require-corp" } },
  worker: { format: "es" },
});
