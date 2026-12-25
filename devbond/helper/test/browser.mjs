// CI check: the built bond helper page proves in a real (headless) Chromium. Serves the build with vite preview,
// calls the page's own prover on a Prover.toml, and writes the proof for `bb verify`.
// Usage: node test/browser.mjs <Prover.toml> <out dir>   (after `vite build --outDir dist-test`)
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { spawn } from "node:child_process";
import { chromium } from "playwright";
import { tomlToInputs } from "../../cli/lib.mjs";

const inputs = tomlToInputs(readFileSync(process.argv[2], "utf8"));
// detached with no shared stdout, so the preview server (a grandchild of npx) can't hold a CI pipe open
const server = spawn("npx", ["vite", "preview", "--outDir", "dist-test", "--port", "4173", "--strictPort"], { stdio: "ignore", detached: true });
await new Promise((r) => setTimeout(r, 4000));
const browser = await chromium.launch();
try {
  const page = await browser.newPage();
  page.on("console", (m) => console.log("page:", m.text()));
  await page.goto("http://localhost:4173/bond/");
  console.log("cross-origin isolated:", await page.evaluate(() => crossOriginIsolated), "threads:", await page.evaluate(() => navigator.hardwareConcurrency));
  const t0 = Date.now();
  page.setDefaultTimeout(10 * 60 * 1000);
  const r = await page.evaluate((i) => window.__sealedBondProve(i), inputs);
  console.log(`browser proof in ${((Date.now() - t0) / 1000).toFixed(1)} s, ${(r.proof.length - 2) / 2} bytes`);
  mkdirSync(process.argv[3], { recursive: true });
  writeFileSync(process.argv[3] + "/proof", Buffer.from(r.proof.slice(2), "hex"));
  writeFileSync(process.argv[3] + "/public_inputs", Buffer.concat(r.publicInputs.map((h) => Buffer.from(h.slice(2).padStart(64, "0"), "hex"))));
} finally {
  await browser.close();
  try { process.kill(-server.pid, "SIGTERM"); } catch {}
}
process.exit(0);
