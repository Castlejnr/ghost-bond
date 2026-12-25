// Bond helper page: the same steps as `bond.mjs identity` and `bond.mjs prove --x-session`, in the dev's browser.
// The X account check comes from Reclaim's QR flow; the request config is signed by our server, which never
// sees the proof (the browser polls Reclaim for it), the handle or any secret.
import { createPublicClient, http, parseAbi, getAddress, isAddress, toHex } from "viem";
import { bscTestnet } from "viem/chains";
import QRCode from "qrcode";
import { ReclaimProofRequest } from "@reclaimprotocol/js-sdk";
import { newSecret, proverInputs, xSessionInputs, burnTagOf, dateToXIdBound } from "../../cli/lib.mjs";

const FACTORY = "0xbcA6AA777D0F1D124E8Dd74765480f6e0A0B7501"; // devbond/DEPLOYMENTS.md
const X_VERIFIER = "0x236C4AF8e0674fB22a139DDE4C2A518CBA819932";
const RPC = "https://bsc-testnet-dataseed.bnbchain.org";
const ID_KEY = "sealed-bond-identity";
const abi = parseAbi([
  "function attestDomain() view returns (bytes32)",
  "function oracleKey() view returns (address)",
  "function burnList() view returns (address)",
  "function witness(uint128 tag) view returns (bool listed, uint32 lowIndex, (uint128 value, uint32 nextIndex, uint128 nextValue) low, uint256[10] path, uint256 currentRoot)",
]);
const client = createPublicClient({ chain: bscTestnet, transport: http(RPC) });

const $ = (id) => document.getElementById(id);
const state = { creator: null, idSecret: null, xProof: null, x: null, bond: null, secretFile: null };

function toast(text) {
  const t = $("toast");
  t.textContent = text;
  t.hidden = false;
  clearTimeout(toast.t);
  toast.t = setTimeout(() => (t.hidden = true), 2200);
}
function fail(e) {
  const el = $("error");
  el.textContent = typeof e === "string" ? e : e?.message || String(e);
  el.hidden = false;
}
function clearError() { $("error").hidden = true; }
function mark(step, done, text = "") {
  const card = $(step);
  card.classList.toggle("done", !!done);
  card.querySelector("[data-state]").textContent = text;
  refresh();
}
function download(name, obj) {
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([JSON.stringify(obj, null, 2)], { type: "application/json" }));
  a.download = name;
  a.click();
  URL.revokeObjectURL(a.href);
}
function refresh() {
  $("prove").disabled = !(state.creator && state.idSecret && state.x);
  $("backup-identity").hidden = !state.idSecret;
}

// 1. launch wallet
function setCreator(v) {
  state.creator = isAddress(v.trim()) ? getAddress(v.trim()) : null;
  mark("step-wallet", state.creator, state.creator ? "Set" : "");
}
$("creator").addEventListener("input", (e) => setCreator(e.target.value));
$("use-wallet").addEventListener("click", async () => {
  clearError();
  if (!window.ethereum) return fail("No browser wallet found. Paste the wallet address instead.");
  const [a] = await window.ethereum.request({ method: "eth_requestAccounts" });
  $("creator").value = a;
  setCreator(a);
});

// 2. bond identity
function setIdentity(id) {
  if (!/^0x[0-9a-fA-F]{64}$/.test(id || "")) return fail("That backup doesn't hold a bond identity.");
  state.idSecret = id;
  localStorage.setItem(ID_KEY, JSON.stringify({ idSecret: id }));
  mark("step-identity", true, "Saved in this browser");
}
const saved = JSON.parse(localStorage.getItem(ID_KEY) || "null");
if (saved?.idSecret) setIdentity(saved.idSecret);
$("new-identity").addEventListener("click", () => {
  if (state.idSecret && !confirm("Make a new identity? A new one starts a new track record. Keep your backup of the old one.")) return;
  setIdentity(newSecret());
  download("bond-identity.json", { idSecret: state.idSecret });
  toast("Identity made and backup downloaded");
});
$("restore-identity").addEventListener("change", async (e) => {
  clearError();
  try { setIdentity(JSON.parse(await e.target.files[0].text()).idSecret); toast("Identity restored"); } catch { fail("That file isn't a bond identity backup."); }
});
$("backup-identity").addEventListener("click", () => download("bond-identity.json", { idSecret: state.idSecret }));

// 3. X account through Reclaim's QR flow
$("start-x").addEventListener("click", async () => {
  clearError();
  if (!state.creator) return fail("Set the launch wallet first.");
  $("start-x").disabled = true;
  try {
    const r = await fetch(`/api/reclaim-config?creator=${state.creator}`);
    if (!r.ok) throw new Error(r.status === 503 ? "The Reclaim keys aren't set up on this server yet." : `Couldn't start the check (${r.status}).`);
    const { config } = await r.json();
    const req = await ReclaimProofRequest.fromJsonString(config);
    const url = await req.getRequestUrl();
    await QRCode.toCanvas($("qr"), url, { width: 240, margin: 0 });
    $("qr-link").href = url;
    $("qr-box").hidden = false;
    await req.startSession({
      onSuccess: async (proof) => {
        try {
          const p = Array.isArray(proof) ? proof[0] : proof;
          const x = await xSessionInputs(p);
          state.xProof = p;
          state.x = x;
          $("qr-box").hidden = true;
          const res = $("x-result");
          res.textContent = `Checked @${x.xHandle}: ${x.followers.toLocaleString()} followers, ${x.posts.toLocaleString()} posts. This stays on this page.`;
          res.hidden = false;
          $("min-followers").max = x.followers;
          $("min-posts").max = x.posts;
          $("min-followers").value = Math.min(Number($("min-followers").value), x.followers);
          $("min-posts").value = Math.min(Number($("min-posts").value), x.posts);
          mark("step-x", true, "Proved");
        } catch (e) { fail(e); }
      },
      onError: (e) => { $("qr-box").hidden = true; fail(e); $("start-x").disabled = false; },
    });
  } catch (e) {
    fail(e);
    $("start-x").disabled = false;
  }
});

// 5. bond proof, made here
const STAGES = { chain: [10, "Reading the burned list and the X Verifier on BNB testnet…"], witness: [25, "Building the private inputs…"], prove: [45, "Making the proof. This takes a minute or two…"], check: [95, "Checking the proof…"] };
function stage(s) {
  const [pct, text] = STAGES[s];
  document.querySelector("#progress .bar span").style.width = pct + "%";
  $("progress-text").textContent = text;
}
$("prove").addEventListener("click", async () => {
  clearError();
  $("prove").disabled = true;
  $("progress").hidden = false;
  $("done").hidden = true;
  try {
    stage("chain");
    const minFollowers = Number($("min-followers").value || 0), minPosts = Number($("min-posts").value || 0);
    if (minFollowers > state.x.followers || minPosts > state.x.posts) throw new Error("A floor is above the account's real count.");
    const before = new Date(Date.now() - Number($("before").value) * 365.25 * 864e5);
    const [domainSep, oracle, bl] = await Promise.all([
      client.readContract({ address: FACTORY, abi, functionName: "attestDomain" }),
      client.readContract({ address: X_VERIFIER, abi, functionName: "oracleKey" }),
      client.readContract({ address: FACTORY, abi, functionName: "burnList" }),
    ]);
    const [listed, lowIndex, low, path, root] = await client.readContract({ address: bl, abi, functionName: "witness", args: [burnTagOf(state.x.xId)] });
    if (listed) throw new Error("This X account broke a bond before, so it can't bond again.");
    const burned = { lowValue: low.value, lowNextIndex: BigInt(low.nextIndex), lowNextValue: low.nextValue, lowIndex: Number(lowIndex), path: path.map((x) => toHex(x, { size: 32 })), root: toHex(root, { size: 32 }) };
    const secret = newSecret();
    const xIdMax = dateToXIdBound(before);
    const r = await proverInputs({ secret, idSecret: state.idSecret, burned, attestation: null, signature: null, xSession: state.xProof, oracle, minFollowers, minPosts, creator: state.creator, domainSep, xIdMax });
    const [{ proveBond }, { default: circuit }] = await Promise.all([import("./prover.js"), import("../../circuits/sealed_bond/target/sealed_bond.json")]);
    const { proof } = await proveBond(circuit, r.inputs, stage);
    state.secretFile = { secret, creator: state.creator, xHandle: state.x.xHandle, xId: state.x.xId.toString() };
    state.bond = {
      creator: state.creator, commitment: toHex(r.commitment, { size: 32 }), repId: toHex(r.repId, { size: 32 }),
      ethosMinScore: 0, ethosTimestamp: "0", xSource: 1, xTimestamp: r.xSession.timestamp, minFollowers, minPosts,
      burnedRoot: r.burnedRoot, xIdMax: xIdMax.toString(), accountBefore: before.toISOString(), domain: domainSep, oracle: r.oracleAddr, proof,
    };
    document.querySelector("#progress .bar span").style.width = "100%";
    $("progress").hidden = true;
    $("done").hidden = false;
    mark("step-prove", true, "Ready");
    download("bond-secret.json", state.secretFile);
  } catch (e) {
    $("progress").hidden = true;
    fail(e);
  } finally {
    refresh();
  }
});
$("copy-proof").addEventListener("click", async () => { await navigator.clipboard.writeText(JSON.stringify(state.bond)); toast("Bond proof copied"); });
$("dl-proof").addEventListener("click", () => download("bond-proof.json", state.bond));
$("dl-secret").addEventListener("click", () => download("bond-secret.json", state.secretFile));
refresh();

// for the CI browser test: prove from given inputs with the page's own bundle
window.__sealedBondProve = async (inputs) => {
  const [{ proveBond }, { default: circuit }] = await Promise.all([import("./prover.js"), import("../../circuits/sealed_bond/target/sealed_bond.json")]);
  return proveBond(circuit, inputs);
};
