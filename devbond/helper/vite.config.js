import { defineConfig } from "vite";

// Built into relayer/bond/ so it ships on the relayer's Vercel project at /bond/.
export default defineConfig({
  base: "/bond/",
  build: { outDir: "../../relayer/bond", emptyOutDir: true, target: "esnext" },
  optimizeDeps: { exclude: ["@aztec/bb.js", "@noir-lang/noir_js", "@noir-lang/acvm_js", "@noirc_abi"], esbuildOptions: { target: "esnext" } },
  server: { fs: { allow: ["../.."] } },
  worker: { format: "es" },
});
