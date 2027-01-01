// Calls page: stake BNB on a call for a Sealed Dev Bond launch, follow it, take the reward when the target hits,
// leave early, or claim a share as a buyer who came in after a call that was left. Vouchers claim their share of the
// dev's early-sale penalty here too. Everything reads and writes the chain from this browser.
import { createPublicClient, createWalletClient, custom, http, parseAbi, isAddress, getAddress, parseEther, formatEther } from "viem";
import { bscTestnet } from "viem/chains";

const RPC = "https://bsc-testnet-dataseed.bnbchain.org";
const RELAYER = "https://ghostbond.vercel.app";
const SLIPPAGE_BPS = 500n; // 5%, for a taxed token on a thin testnet pool

const launchAbi = parseAbi([
  "function token() view returns (address)",
  "function calls() view returns (address)",
  "function desk() view returns (address)",
  "function phaseCode() view returns (uint256)",
  "function unlockAt() view returns (uint64)",
  "function vouches(address) view returns (uint256)",
]);
const callsAbi = parseAbi([
  "function pot() view returns (uint256)",
  "function pool() view returns (address)",
  "function callCount() view returns (uint256)",
  "function getCall(uint256 id) view returns ((address caller, uint16 target, uint8 status, bool broken, uint64 start, uint64 leftAt, uint128 stake, uint128 tokens, uint256 entryPrice, uint256 reward, uint256 proceeds, uint256 buyersPart, bytes32 buyersRoot, uint256 buyersWeight))",
  "function checks(uint256 id) view returns (uint256 cumulative, uint64 at)",
  "function rewardIfHitNow(uint256 id) view returns (uint256)",
  "function records(address) view returns (uint32 calls, uint32 hits, uint32 left, uint32 broken)",
  "function buyerClaimed(uint256 id, address buyer) view returns (bool)",
  "function callerCut(uint256 stake, uint256 proceeds) pure returns (uint256)",
  "function call(uint16 target, uint256 minTokens) payable returns (uint256)",
  "function startCheck(uint256 id)",
  "function hit(uint256 id)",
  "function leave(uint256 id, uint256 minBnb)",
  "function settleBroken(uint256 id, uint256 minBnb)",
  "function expireList(uint256 id)",
  "function claimBuyer(uint256 id, address buyer, uint256 weight, bytes32[] proof)",
]);
const deskAbi = parseAbi([
  "function penaltyOf(address) view returns (uint256)",
  "function claimPenalty()",
  "function voucherPenaltyTotal() view returns (uint256)",
  "function broken() view returns (bool)",
]);
const pairAbi = parseAbi([
  "function token0() view returns (address)",
  "function getReserves() view returns (uint112, uint112, uint32)",
]);

const PHASES = ["Raising", "Trading", "Kept", "Broken", "Refunding"];
const STATUS = { 1: "Open", 2: "Hit", 3: "Left, waiting for the buyer list", 4: "Settled" };
const CHECK_MIN = 30 * 60, CHECK_MAX = 2 * 60 * 60, LIST_WINDOW = 3 * 24 * 60 * 60;

const pub = createPublicClient({ chain: bscTestnet, transport: http(RPC) });
const $ = (id) => document.getElementById(id);
const s = { launch: null, token: null, calls: null, desk: null, pair: null, phase: null, account: null, wallet: null };

const bnb = (v) => `${Number(formatEther(v)).toLocaleString(undefined, { maximumFractionDigits: 4 })} tBNB`;
const tok = (v) => Number(formatEther(v)).toLocaleString(undefined, { maximumFractionDigits: 2 });
const now = () => Math.floor(Date.now() / 1000);
function toast(text) {
  const t = $("toast");
  t.textContent = text;
  t.hidden = false;
  clearTimeout(toast.t);
  toast.t = setTimeout(() => (t.hidden = true), 2600);
}
function fail(e) {
  const el = $("error");
  el.textContent = (e?.shortMessage || e?.message || String(e)).split("\n")[0];
  el.hidden = false;
}
function mark(step, done, text = "") {
  $(step).classList.toggle("done", !!done);
  $(step).querySelector("[data-state]").textContent = text;
}

async function reserves() {
  const [t0, [r0, r1]] = await Promise.all([
    pub.readContract({ address: s.pair, abi: pairAbi, functionName: "token0" }),
    pub.readContract({ address: s.pair, abi: pairAbi, functionName: "getReserves" }),
  ]);
  return t0.toLowerCase() === s.token.toLowerCase() ? { token: r0, bnb: r1 } : { token: r1, bnb: r0 };
}
const outFor = (amountIn, rIn, rOut) => (amountIn * 997n * rOut) / (rIn * 1000n + amountIn * 997n);

async function load() {
  $("error").hidden = true;
  const a = $("launch").value.trim();
  if (!isAddress(a)) return fail("That isn't a launch address.");
  s.launch = getAddress(a);
  history.replaceState(null, "", `?launch=${s.launch}`);
  try {
    const [token, calls, desk, phase, unlockAt] = await Promise.all(
      ["token", "calls", "desk", "phaseCode", "unlockAt"].map((f) => pub.readContract({ address: s.launch, abi: launchAbi, functionName: f })),
    );
    Object.assign(s, { token, calls, desk, phase: Number(phase) });
    if (/^0x0{40}$/.test(calls)) {
      $("launch-info").hidden = false;
      $("launch-info").textContent = `${PHASES[s.phase] ?? "Unknown"}. Calls open once the token trades on its pool.`;
      mark("step-launch", true, PHASES[s.phase] ?? "");
      return refresh();
    }
    const [pot, pair, count] = await Promise.all([
      pub.readContract({ address: calls, abi: callsAbi, functionName: "pot" }),
      pub.readContract({ address: calls, abi: callsAbi, functionName: "pool" }),
      pub.readContract({ address: calls, abi: callsAbi, functionName: "callCount" }),
    ]);
    s.pair = pair;
    const unlock = new Date(Number(unlockAt) * 1000).toLocaleDateString();
    $("launch-info").hidden = false;
    $("launch-info").textContent = `${PHASES[s.phase] ?? "Unknown"} · unlocks ${unlock} · caller pot ${tok(pot)} tokens · ${count} calls so far`;
    mark("step-launch", true, PHASES[s.phase] ?? "");
    await refresh();
  } catch (e) {
    fail(e);
  }
}

async function connect() {
  if (!window.ethereum) return fail("No wallet found in this browser.");
  try {
    const [account] = await window.ethereum.request({ method: "eth_requestAccounts" });
    try {
      await window.ethereum.request({ method: "wallet_switchEthereumChain", params: [{ chainId: "0x61" }] });
    } catch {
      /* the wallet asks the user itself */
    }
    s.account = getAddress(account);
    s.wallet = createWalletClient({ chain: bscTestnet, transport: custom(window.ethereum), account: s.account });
    mark("step-wallet", true, `${s.account.slice(0, 6)}…${s.account.slice(-4)}`);
    await refresh();
  } catch (e) {
    fail(e);
  }
}

async function send(label, req) {
  $("error").hidden = true;
  try {
    const hash = await s.wallet.writeContract({ ...req, account: s.account, chain: bscTestnet });
    toast(`${label}: sent, waiting for the block`);
    const r = await pub.waitForTransactionReceipt({ hash });
    toast(r.status === "success" ? `${label}: done` : `${label}: reverted`);
    await refresh();
  } catch (e) {
    fail(e);
  }
}

async function preview() {
  const btn = $("make-call");
  const open = s.calls && !/^0x0{40}$/.test(s.calls) && (s.phase === 1 || s.phase === 2);
  btn.disabled = !open || !s.account;
  if (!open) return ($("call-preview").textContent = s.calls ? "Calls are closed for this launch." : "");
  let stake;
  try {
    stake = parseEther($("stake").value.trim() || "0");
  } catch {
    btn.disabled = true;
    return ($("call-preview").textContent = "Type an amount in BNB.");
  }
  if (stake < parseEther("0.01")) {
    btn.disabled = true;
    return ($("call-preview").textContent = "The smallest call is 0.01 BNB.");
  }
  const r = await reserves();
  const out = outFor(stake, r.bnb, r.token);
  $("call-preview").textContent = `About ${tok(out)} tokens get locked, before the token's buy tax. You can leave any time.`;
}

async function makeCall() {
  const stake = parseEther($("stake").value.trim());
  const target = Number($("target").value);
  const r = await reserves();
  const minTokens = (outFor(stake, r.bnb, r.token) * (10_000n - SLIPPAGE_BPS * 3n)) / 10_000n; // room for the buy tax
  await send("Call", { address: s.calls, abi: callsAbi, functionName: "call", args: [target, minTokens], value: stake });
}

async function leaveMin(tokens) {
  const r = await reserves();
  return (outFor(tokens, r.token, r.bnb) * (10_000n - SLIPPAGE_BPS * 3n)) / 10_000n;
}

function button(text, onClick, secondary = false) {
  const b = document.createElement("button");
  b.textContent = text;
  if (secondary) b.className = "secondary";
  b.onclick = onClick;
  return b;
}

async function renderCall(id, c) {
  const card = document.createElement("div");
  card.className = "result";
  const x = c.target / 100;
  const lines = [`<strong>Call ${id}</strong> · ${x}x · ${bnb(c.stake)} · ${tok(c.tokens)} tokens locked`, STATUS[c.status] ?? ""];
  const row = document.createElement("div");
  row.className = "row";
  if (c.status === 1) {
    const [chk, reward] = await Promise.all([
      pub.readContract({ address: s.calls, abi: callsAbi, functionName: "checks", args: [id] }),
      pub.readContract({ address: s.calls, abi: callsAbi, functionName: "rewardIfHitNow", args: [id] }),
    ]);
    const at = Number(chk[1]);
    lines.push(`Reward if it hits now: ${tok(reward)} tokens.`);
    if (s.phase === 3) {
      lines.push("The dev broke the bond before this call hit, so it settles like a left call.");
      row.append(button("Settle", async () => send("Settle", { address: s.calls, abi: callsAbi, functionName: "settleBroken", args: [id, await leaveMin(c.tokens)] })));
    } else if (at === 0 || now() - at > CHECK_MAX) {
      lines.push("Start a price check when you think the target is reached. It compares the 30-minute average price with your target.");
      row.append(button("Start price check", () => send("Price check", { address: s.calls, abi: callsAbi, functionName: "startCheck", args: [id] })));
    } else if (now() - at < CHECK_MIN) {
      lines.push(`Price check running. You can claim from ${new Date((at + CHECK_MIN) * 1000).toLocaleTimeString()} if the average is at the target.`);
    } else {
      row.append(button("Claim the hit", () => send("Hit", { address: s.calls, abi: callsAbi, functionName: "hit", args: [id] })));
    }
    if (s.phase !== 3) {
      row.append(button("Leave early", async () => {
        if (!confirm("Leaving sells your locked tokens. If anyone bought after your call, part of the sale goes to them. Leave now?")) return;
        send("Leave", { address: s.calls, abi: callsAbi, functionName: "leave", args: [id, await leaveMin(c.tokens)] });
      }, true));
    }
  } else if (c.status === 3) {
    lines.push(`Sold for ${bnb(c.proceeds)}. The buyer list is built from the pool's public trades.`);
    if (now() - Number(c.leftAt) > LIST_WINDOW) {
      row.append(button("Close without a list", () => send("Close", { address: s.calls, abi: callsAbi, functionName: "expireList", args: [id] }), true));
    } else {
      row.append(button("Ask for the buyer list", async () => {
        try {
          const r = await fetch(`${RELAYER}/api/buyers?calls=${s.calls}&id=${id}`, { method: "POST" });
          const j = await r.json();
          if (!r.ok) throw new Error(j.error || "the list server didn't answer");
          toast(j.posted ? "Buyer list posted" : "The list isn't posted yet");
          await refresh();
        } catch (e) {
          fail(e);
        }
      }, true));
    }
  } else if (c.status === 2) {
    lines.push(`Paid ${tok(c.tokens)} tokens back and a ${tok(c.reward)} token reward.`);
  } else if (c.status === 4) {
    lines.push(`Sold for ${bnb(c.proceeds)}. ${bnb(c.buyersPart)} went to the buyers who held.`);
  }
  card.innerHTML = lines.map((l) => `<p class="hint" style="margin:4px 0">${l}</p>`).join("");
  if (row.children.length) card.append(row);
  return card;
}

async function buyerClaims(count) {
  // Settled calls with a buyer list: offer each connected buyer their part.
  const out = [];
  for (let id = 0n; id < count; id++) {
    const c = await pub.readContract({ address: s.calls, abi: callsAbi, functionName: "getCall", args: [id] });
    if (c.status !== 4 || c.buyersWeight === 0n) continue;
    const claimed = await pub.readContract({ address: s.calls, abi: callsAbi, functionName: "buyerClaimed", args: [id, s.account] });
    if (claimed) continue;
    try {
      const j = await (await fetch(`${RELAYER}/api/buyers?calls=${s.calls}&id=${id}`)).json();
      const me = (j.buyers || []).find((b) => b.buyer.toLowerCase() === s.account.toLowerCase());
      if (!me || j.root !== c.buyersRoot) continue;
      const amount = (c.buyersPart * BigInt(me.weight)) / c.buyersWeight;
      out.push({ id, me, amount });
    } catch {
      /* list server unreachable: skip */
    }
  }
  return out;
}

async function refresh() {
  await preview().catch(() => {});
  const box = $("my-calls");
  if (!s.calls || /^0x0{40}$/.test(s.calls) || !s.account) return;
  const count = await pub.readContract({ address: s.calls, abi: callsAbi, functionName: "callCount" });
  const [rec, mine, claims] = await Promise.all([
    pub.readContract({ address: s.calls, abi: callsAbi, functionName: "records", args: [s.account] }),
    (async () => {
      const list = [];
      for (let id = 0n; id < count; id++) {
        const c = await pub.readContract({ address: s.calls, abi: callsAbi, functionName: "getCall", args: [id] });
        if (c.caller.toLowerCase() === s.account.toLowerCase()) list.push([id, c]);
      }
      return list;
    })(),
    buyerClaims(count),
  ]);
  box.replaceChildren();
  const recLine = document.createElement("p");
  recLine.className = "hint";
  recLine.textContent = `Your record on this launch: ${rec[0]} calls, ${rec[1]} hit, ${rec[2]} left early, ${rec[3]} broken.`;
  box.append(recLine);
  for (const [id, c] of mine.reverse()) box.append(await renderCall(id, c));
  for (const { id, me, amount } of claims) {
    const card = document.createElement("div");
    card.className = "result";
    card.innerHTML = `<p class="hint" style="margin:4px 0">You bought after call ${id} and held. Your share: <strong>${bnb(amount)}</strong>.</p>`;
    const row = document.createElement("div");
    row.className = "row";
    row.append(button("Claim", () => send("Buyer claim", { address: s.calls, abi: callsAbi, functionName: "claimBuyer", args: [id, s.account, BigInt(me.weight), me.proof] })));
    card.append(row);
    box.append(card);
  }
  mark("step-mine", mine.length > 0, mine.length ? `${mine.length}` : "");

  const [myVouch, penalty] = await Promise.all([
    pub.readContract({ address: s.launch, abi: launchAbi, functionName: "vouches", args: [s.account] }),
    pub.readContract({ address: s.desk, abi: deskAbi, functionName: "penaltyOf", args: [s.account] }),
  ]);
  const info = $("voucher-info");
  info.hidden = false;
  info.textContent = myVouch === 0n ? "You didn't vouch for this launch." : `You vouched ${bnb(myVouch)}. Your share of early-sale penalties to claim: ${bnb(penalty)}.`;
  $("claim-penalty").disabled = penalty === 0n;
}

$("load").onclick = load;
$("connect").onclick = connect;
$("make-call").onclick = () => makeCall().catch(fail);
$("claim-penalty").onclick = () => send("Voucher claim", { address: s.desk, abi: deskAbi, functionName: "claimPenalty" });
$("stake").oninput = () => preview().catch(() => {});
window.ethereum?.on?.("accountsChanged", () => connect());
const q = new URLSearchParams(location.search).get("launch");
if (q) {
  $("launch").value = q;
  load();
}
