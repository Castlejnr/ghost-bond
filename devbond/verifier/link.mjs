// Links the bb-generated HonkVerifier for deployment through the deterministic CREATE2 deployer
// (0x4e59b44847b379578588920ca78fbf26c0b4956c, salt 0): each external library gets a fixed address,
// those addresses are written into the verifier's creation code, and everything goes to one JSON file.
import { readFileSync, writeFileSync, readdirSync } from "node:fs";
import { keccak256, getContractAddress } from "viem";

const DEPLOYER = "0x4e59b44847b379578588920ca78fbf26c0b4956c";
const SALT = "0x" + "00".repeat(32);
const out = new URL("./out/BondHonkVerifier.sol/", import.meta.url).pathname;
const art = (name) => JSON.parse(readFileSync(out + name + ".json", "utf8"));
const target = process.argv[2];

function link(bytecode, refs, addresses) {
  let code = bytecode.slice(2);
  for (const [, libs] of Object.entries(refs || {})) {
    for (const [lib, spots] of Object.entries(libs)) {
      const addr = addresses[lib];
      if (!addr) throw new Error("no address for " + lib);
      for (const { start, length } of spots) {
        code = code.slice(0, start * 2) + addr.slice(2).toLowerCase() + code.slice((start + length) * 2);
      }
    }
  }
  if (code.includes("__$")) throw new Error("unlinked placeholder left");
  return "0x" + code;
}

const v = art("HonkVerifier");
const needed = new Set();
for (const libs of Object.values(v.bytecode.linkReferences || {})) for (const lib of Object.keys(libs)) needed.add(lib);
const addresses = {};
const libs = [];
// libraries may link other libraries: resolve leaves first
const pending = [...needed];
let guard = 0;
while (pending.length && guard++ < 50) {
  const name = pending.shift();
  const a = art(name);
  const deps = Object.values(a.bytecode.linkReferences || {}).flatMap((x) => Object.keys(x));
  for (const d of deps) if (!needed.has(d)) { needed.add(d); pending.push(d); }
  if (deps.some((d) => !addresses[d])) { pending.push(name); continue; }
  const initcode = link(a.bytecode.object, a.bytecode.linkReferences, addresses);
  const address = getContractAddress({ opcode: "CREATE2", from: DEPLOYER, salt: SALT, bytecodeHash: keccak256(initcode) });
  addresses[name] = address;
  libs.push({ name, address, initcode });
}
const verifier = link(v.bytecode.object, v.bytecode.linkReferences, addresses);
const json = { deployer: DEPLOYER, libCount: libs.length, libs, verifier };
writeFileSync(target, JSON.stringify(json, null, 1));
console.log(`linked HonkVerifier with ${libs.length} libraries: ${libs.map((l) => l.name + "@" + l.address).join(", ")}`);
console.log(`verifier initcode bytes: ${(verifier.length - 2) / 2}`);
void readdirSync;
