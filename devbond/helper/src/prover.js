// Makes the Sealed Dev Bond proof in this browser: the private inputs (handle, X id, secrets) never leave it.
import { Noir } from "@noir-lang/noir_js";
import { UltraHonkBackend, Barretenberg } from "@aztec/bb.js";

const toHex = (u8) => "0x" + Array.from(u8, (b) => b.toString(16).padStart(2, "0")).join("");

/** circuit: target/sealed_bond.json; inputs: lib.mjs proverInputs().inputs; onStage(name) reports progress. */
export async function proveBond(circuit, inputs, onStage = () => {}) {
  onStage("witness");
  const noir = new Noir(circuit);
  const { witness } = await noir.execute(inputs);
  onStage("prove");
  const threads = typeof navigator !== "undefined" ? Math.min(navigator.hardwareConcurrency || 1, 8) : 4;
  // the circuit has about 1.12M gates (the Reclaim Builder X claim is a longer preimage), so it needs 2^21 points
  const api = await Barretenberg.new({ threads: globalThis.crossOriginIsolated === false ? 1 : threads, srsSize: 2 ** 21 });
  try {
    const backend = new UltraHonkBackend(circuit.bytecode, api);
    const p = await backend.generateProof(witness, { verifierTarget: "evm" });
    onStage("check");
    if (!(await backend.verifyProof(p, { verifierTarget: "evm" }))) throw new Error("the proof did not verify");
    return { proof: toHex(p.proof), publicInputs: p.publicInputs };
  } finally {
    await api.destroy?.();
  }
}
