// Bond helper page: the same steps as `bond.mjs identity` and `bond.mjs prove --x-session`, in the dev's browser.
// The X account check is Sign in with X: the dev approves in X's own app, our server signs only the floors'
// inputs for the launch wallet and stores nothing, and the proof made here keeps the account off the chain.
import { createPublicClient, http, parseAbi, getAddress, isAddress, toHex } from "viem";
import { bscTestnet } from "viem/chains";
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

// 3. X account: Sign in with X. The dev approves read access in X's own app or site (no password typed here);
// our server reads the account once, signs only followers and post dates for this launch wallet, revokes X's
// access and stores nothing. The signed result comes back in this page's URL fragment, which no server sees.
const WALLET_KEY = "sealed-bond-wallet";
const b64urlJson = (s) => JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0))));
const day = (s) => new Date(s * 1000).toLocaleDateString(undefined, { month: "short", day: "numeric" });

async function useX(check) {
  const x = await xSessionInputs(check, state.creator);
  state.x = x;
  state.xProof = check;
  const res = $("x-result");
  res.textContent = `Checked @${x.xHandle}: ${x.followers.toLocaleString()} followers, `
    + (x.active ? `active (newest post ${day(check.post1At)}, 10th newest ${day(check.post10At)}).` : "not active by the 10-posts rule yet.")
    + " This stays on this page.";
  res.hidden = false;
  $("min-followers").max = x.followers;
  $("min-followers").value = Math.min(Number($("min-followers").value), x.followers);
  $("active").checked = x.active;
  $("active").disabled = !x.active;
  mark("step-x", true, "Proved");
}

$("start-x").addEventListener("click", () => {
  clearError();
  if (!state.creator) return fail("Set the launch wallet first.");
  sessionStorage.setItem(WALLET_KEY, state.creator);
  location.href = `/api/x-login?wallet=${state.creator}`;
});

// back from X: the signed check (or what stopped it) is in the fragment; take it and clear the address bar
{
  const h = new URLSearchParams(location.hash.slice(1));
  const saved = sessionStorage.getItem(WALLET_KEY);
  if (h.has("xcheck") || h.has("xerror")) history.replaceState(null, "", location.pathname);
  const why = { declined: "You didn't approve on X, so nothing was checked.", expired: "The sign-in took too long. Tap Sign in with X again.", "not-set-up": "Sign in with X isn't set up on this server yet." };
  queueMicrotask(async () => {
    if (saved && !state.creator) { $("creator").value = saved; setCreator(saved); }
    try {
      if (h.has("xcheck")) await useX(b64urlJson(h.get("xcheck")));
      else if (h.has("xerror")) fail(why[h.get("xerror")] ?? `X didn't answer (${h.get("xerror")}). Try again in a few minutes.`);
    } catch (e) { fail(e); }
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
    const minFollowers = Number($("min-followers").value || 0), minPosts = $("active").checked ? 10 : 0;
    if (minFollowers > state.x.followers) throw new Error("The follower floor is above the account's real count.");
    const before = new Date(Date.now() - Number($("before").value) * 365.25 * 864e5);
    const [domainSep, bl] = await Promise.all([
      client.readContract({ address: FACTORY, abi, functionName: "attestDomain" }),
      client.readContract({ address: FACTORY, abi, functionName: "burnList" }),
    ]);
    const [listed, lowIndex, low, path, root] = await client.readContract({ address: bl, abi, functionName: "witness", args: [burnTagOf(state.x.xId)] });
    if (listed) throw new Error("This X account broke a bond before, so it can't bond again.");
    const burned = { lowValue: low.value, lowNextIndex: BigInt(low.nextIndex), lowNextValue: low.nextValue, lowIndex: Number(lowIndex), path: path.map((x) => toHex(x, { size: 32 })), root: toHex(root, { size: 32 }) };
    const secret = newSecret();
    const xIdMax = dateToXIdBound(before);
    const r = await proverInputs({ secret, idSecret: state.idSecret, burned, attestation: null, signature: null, xSession: state.xProof, minFollowers, minPosts, creator: state.creator, domainSep, xIdMax });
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
