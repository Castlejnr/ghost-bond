// Bond helper page: the same steps as `bond.mjs identity` and `bond.mjs prove --x-session`, in the dev's browser.
// The X account check runs in Reclaim's own page (QR or link). Our server only opens the session and passes the
// result through from Reclaim to this page; it stores nothing, and the proof is checked by the bond circuit.
import { createPublicClient, http, parseAbi, getAddress, isAddress, toHex } from "viem";
import { bscTestnet } from "viem/chains";
import QRCode from "qrcode";
import { newSecret, proverInputs, xSessionInputs, burnTagOf, dateToXIdBound } from "../../cli/lib.mjs";

const FACTORY = "0x98ee617b93044BB65b24d9b793b9086E986E0779"; // devbond/DEPLOYMENTS.md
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

// 3. X account through Reclaim's own page
const b64urlJson = (s) => JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0))));
// The signed result's request proofs, in the claimData + signatures shape the circuit's JS checks read.
export function proofsOf(result) {
  const jws = typeof result === "string" ? JSON.parse(result) : result;
  if (!jws?.payload) throw new Error("Reclaim sent no signed result.");
  const payload = b64urlJson(jws.payload);
  if (payload.verification_session?.status !== "success") throw new Error("The X check didn't finish.");
  return (payload.results ?? []).flatMap((r) => (r.requests ?? []).map((q) => q.proof)).filter(Boolean);
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// each new check bumps this, so an older check's polling stops when the dev asks for a fresh code
let xRun = 0;
const SUPERSEDED = new Error("superseded");

async function waitForResult(sessionId, run) {
  const until = Date.now() + 20 * 60 * 1000;
  while (Date.now() < until) {
    if (run !== xRun) throw SUPERSEDED;
    const r = await fetch(`/api/reclaim-result?session=${sessionId}`, { cache: "no-store" });
    if (!r.ok) throw new Error(`Couldn't read the X check (${r.status}).`);
    const j = await r.json();
    if (j.status === "success") return j.result;
    if (j.status === "success_no_payload") throw new Error("Reclaim finished the check but no longer has its result. Tap Get a new code and run it again.");
    if (j.status !== "pending") throw new Error(`The X check ended (${j.status}). Tap Get a new code to run it again.`);
    await sleep(3000);
  }
  throw new Error("The X check timed out. Start it again.");
}

async function useX(result, sessionId) {
  let x = null, last = null;
  try {
    for (const p of proofsOf(result)) {
      try { x = await xSessionInputs(p, state.creator); state.xProof = p; break; } catch (e) { last = e; }
    }
  } catch (e) { last = e; }
  if (!x) {
    // Reclaim's result is in a format the bond circuit doesn't read yet: let the dev keep it (it stays on this
    // device until they choose to share it), so the circuit can be matched to it. Not acknowledged, so it stays
    // fetchable for this session.
    $("qr-box").hidden = true;
    const res = $("x-result");
    res.textContent = "Reclaim checked your account, but the bond proof can't read this result yet. ";
    const b = document.createElement("button");
    b.textContent = "Save Reclaim's result";
    b.addEventListener("click", () => download("reclaim-result.json", { sessionId, result: typeof result === "string" ? JSON.parse(result) : result }));
    res.append(b);
    res.hidden = false;
    throw last ?? new Error("Reclaim's result has no X account proof.");
  }
  state.x = x;
  sessionStorage.removeItem("sealed-bond-x-session");
  // tell Reclaim this page has the result, so it's deleted there too
  fetch("/api/reclaim-result", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ session: sessionId, ack: true }) }).catch(() => {});
  $("qr-box").hidden = true;
  const res = $("x-result");
  res.textContent = `Checked @${x.xHandle}: ${x.followers.toLocaleString()} followers, ${x.posts.toLocaleString()} posts. This stays on this page.`;
  res.hidden = false;
  $("min-followers").max = x.followers;
  $("min-posts").max = x.posts;
  $("min-followers").value = Math.min(Number($("min-followers").value), x.followers);
  $("min-posts").value = Math.min(Number($("min-posts").value), x.posts);
  mark("step-x", true, "Proved");
}

async function runX(sessionId, url) {
  const run = ++xRun;
  // the dev can always ask for a fresh code (say they left Reclaim's page and the old check ended)
  $("start-x").textContent = "Get a new code";
  $("start-x").disabled = false;
  if (url) {
    await QRCode.toCanvas($("qr"), url, { width: 240, margin: 0 });
    $("qr-link").href = url;
    $("qr-box").hidden = false;
  }
  const result = await waitForResult(sessionId, run);
  if (run !== xRun) throw SUPERSEDED;
  await useX(result, sessionId);
}

$("start-x").addEventListener("click", async () => {
  clearError();
  if (!state.creator) return fail("Set the launch wallet first.");
  $("start-x").disabled = true;
  try {
    const r = await fetch("/api/reclaim-session", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ creator: state.creator }) });
    if (!r.ok) {
      const why = (await r.json().catch(() => ({})))?.error;
      throw new Error(r.status === 503 && !why ? "The X check isn't set up on this server yet." : `Couldn't start the check (${r.status})${why ? `: ${why}` : "."}`);
    }
    const { sessionId, verificationUrl } = await r.json();
    sessionStorage.setItem("sealed-bond-x-session", JSON.stringify({ sessionId, verificationUrl, creator: state.creator }));
    await runX(sessionId, verificationUrl);
  } catch (e) {
    if (e === SUPERSEDED) return;
    $("qr-box").hidden = true;
    fail(e);
    $("start-x").disabled = false;
  }
});

// a reload while the check is open picks the same session back up
{
  const saved = JSON.parse(sessionStorage.getItem("sealed-bond-x-session") || "null");
  if (saved?.sessionId) queueMicrotask(() => {
    if (!state.creator) { $("creator").value = saved.creator; setCreator(saved.creator); }
    if (state.creator !== saved.creator) return;
    runX(saved.sessionId, saved.verificationUrl).catch((e) => { if (e === SUPERSEDED) return; $("qr-box").hidden = true; fail(e); $("start-x").disabled = false; });
  });
}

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
