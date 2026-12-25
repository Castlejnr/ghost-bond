// CI check: the browser prover's code path (noir_js + bb.js, EVM target) makes a proof that the bb CLI and
// the deployed verifier accept. Usage: node test/prove-node.mjs <Prover.toml> <out dir>
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { proveBond } from "../src/prover.js";
import { tomlToInputs } from "../../cli/lib.mjs";

const dir = new URL("../../circuits/sealed_bond/", import.meta.url).pathname;
const circuit = JSON.parse(readFileSync(dir + "target/sealed_bond.json", "utf8"));
const inputs = tomlToInputs(readFileSync(process.argv[2], "utf8"));
const t0 = Date.now();
const r = await proveBond(circuit, inputs, (s) => console.log(`${((Date.now() - t0) / 1000).toFixed(1)}s ${s}`));
console.log(`proved in ${((Date.now() - t0) / 1000).toFixed(1)} s, ${(r.proof.length - 2) / 2} bytes, ${r.publicInputs.length} public inputs`);
const out = process.argv[3];
mkdirSync(out, { recursive: true });
writeFileSync(out + "/proof", Buffer.from(r.proof.slice(2), "hex"));
writeFileSync(out + "/public_inputs", Buffer.concat(r.publicInputs.map((h) => Buffer.from(h.slice(2).padStart(64, "0"), "hex"))));
process.exit(0);
