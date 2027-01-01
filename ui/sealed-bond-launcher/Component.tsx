import { useRef, useState, type CSSProperties, type ReactNode } from "react";

// Sealed Dev Bond: Flap Launcher UI (launcher-config-preview/v1).
//   LauncherConfig: the dev pastes bond-proof.json (made with devbond/cli), sets the raise and the bond terms,
//                   and creates the Launcher. The Launcher only exists if the sealed bond proof verifies.
//   Launcher:       backers see the bond (sealed / kept / broken), the sealed dev's track record across launches
//                   and the BNB at risk; they contribute, claim, refund and vouch; anyone can settle a kept bond
//                   after the unlock date.

type Messages = Record<string, string>;
type Identity = Readonly<{ chainId: number; factoryAddress: string }>;
type Wallet = Readonly<{
  account: string | null;
  chainId: number | null;
  pendingHash?: string | null;
  connect(): void;
  switchChain(): Promise<void>;
}>;
type Action = "contribute" | "claim" | "refund" | "settle" | "vouch" | "withdrawVouch";
type Submission = { status: "success" | "pending" | "reverted" | "unverified"; hash: string; launcherAddress?: string };
type AbiParameter = { name: string; type: string; components?: readonly AbiParameter[] };
type Host = Readonly<{
  wallet?: Wallet;
  quote?(): Promise<string | null>;
  encode?(parameters: readonly AbiParameter[], values: readonly unknown[]): string;
  findSalt?(): Promise<string>;
  submit?(input: { kind: "create"; configuration: string; valueWei: string }
    | { kind: "action"; action: Action; valueWei?: string }): Promise<Submission>;
  checkReceipt?(hash: string): Promise<Submission>;
  refresh?(): void;
  redirect?(path: string): boolean;
  openLauncher?(address: string): void;
}>;
type ConfigProps = { context: Readonly<{ identity: Identity; locale: string }>; messages: Messages; host?: Host };
type Snapshot = Readonly<{
  timeline?: string | null; raised?: string | null; target?: string | null; reputation?: string | null;
  vouched?: string | null; bondTokens?: string | null; backerPool?: string | null; stake?: string | null;
  xIdMax?: string | null; revealedXId?: string | null; creator?: string | null; token?: string | null;
  vault?: string | null; contributed?: string | null; claimed?: string | null; myVouch?: string | null;
}>;
type DetailProps = {
  context: Readonly<{ identity: Identity; locale: string; launcherAddress: string | null; snapshot: Snapshot | null }>;
  messages: Messages;
  host?: Host;
};

// ── look: a wax seal on night paper ───────────────────────────────────────
const night = "#121a2b";
const paper = "#f6f2e8";
const ink = "#1c2233";
const wax = "#b3261e";
const brass = "#c9a227";
const rule = "#d8cfbb";
const moss = "#5b6070";
const shell: CSSProperties = {
  color: ink, background: paper, border: `1px solid ${rule}`, borderRadius: 18, overflow: "hidden",
  fontFamily: '"DM Sans", "PingFang SC", system-ui, sans-serif', lineHeight: 1.5, colorScheme: "light", accentColor: wax,
};
const inset = "clamp(16px, 5vw, 32px)";
const body: CSSProperties = { padding: inset, display: "grid", gap: 22 };
const columns: CSSProperties = { display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(min(100%, 180px), 1fr))", gap: 14 };
const input: CSSProperties = {
  appearance: "none", boxSizing: "border-box", minWidth: 0, width: "100%", minHeight: 44, border: "1px solid #b9ae95",
  borderRadius: 7, padding: "9px 11px", color: ink, background: "#fffdf7", font: "inherit", fontSize: 16,
};
const mono: CSSProperties = { fontFamily: '"IBM Plex Mono", monospace', fontVariantNumeric: "tabular-nums", overflowWrap: "anywhere", margin: "3px 0 0" };
const muted: CSSProperties = { margin: 0, color: moss, fontSize: 13 };
const alert: CSSProperties = { margin: 0, color: wax, fontSize: 13, fontWeight: 600 };

const addressPattern = /^0x(?!0{40}$)[a-f0-9]{40}$/i;
const hashPattern = /^0x[a-f0-9]{64}$/i;
const unsigned = /^(0|[1-9][0-9]{0,77})$/;
const unit = 10n ** 18n;
const xEpochMs = 1288834974657n;
const supportedChain = 97;

const bondConfig: readonly AbiParameter[] = [{
  name: "c", type: "tuple", components: [
    { name: "name", type: "string" }, { name: "symbol", type: "string" }, { name: "meta", type: "string" },
    { name: "salt", type: "bytes32" }, { name: "targetRaise", type: "uint256" }, { name: "saleDuration", type: "uint256" },
    { name: "bondBps", type: "uint16" }, { name: "lockDuration", type: "uint64" }, { name: "slashBps", type: "uint16" },
    { name: "noteSize", type: "uint256" }, { name: "epochLength", type: "uint256" },
    { name: "commitment", type: "uint256" }, { name: "xIdMax", type: "uint256" }, { name: "repId", type: "uint256" },
    { name: "ethosMinScore", type: "uint16" }, { name: "ethosTimestamp", type: "uint64" },
    { name: "voucherRewardBps", type: "uint16" }, { name: "vaultTaxBps", type: "uint16" }, { name: "xSource", type: "uint8" }, { name: "xTimestamp", type: "uint64" },
    { name: "minFollowers", type: "uint32" }, { name: "minPosts", type: "uint32" },
    { name: "revealOnBreak", type: "bool" },
    { name: "buyTaxBps", type: "uint16" }, { name: "sellTaxBps", type: "uint16" }, { name: "taxDuration", type: "uint32" },
    { name: "devTaxBps", type: "uint16" }, { name: "burnTaxBps", type: "uint16" }, { name: "lpTaxBps", type: "uint16" },
    { name: "devShareHeld", type: "bool" }, { name: "callerPotBps", type: "uint16" },
    { name: "burnedRoot", type: "uint256" }, { name: "proof", type: "bytes" },
  ],
}];

function button(disabled = false, secondary = false): CSSProperties {
  return {
    minHeight: 44, borderRadius: 8, padding: "8px 16px", border: secondary ? `1px solid ${rule}` : 0,
    background: secondary ? "transparent" : night, color: secondary ? ink : "#fdf6e3", font: "inherit", fontSize: 14,
    fontWeight: 700, opacity: disabled ? 0.5 : 1, cursor: disabled ? "default" : "pointer",
  };
}

function asUnits(value: string | null | undefined) {
  return typeof value === "string" && unsigned.test(value) ? BigInt(value) : null;
}

function decimal(value: bigint, digits = 18) {
  const d = 10n ** BigInt(digits);
  const fraction = (value % d).toString().padStart(digits, "0").replace(/0+$/, "").slice(0, 6);
  return `${value / d}${fraction ? "." + fraction : ""}`;
}

function bnb(value: bigint | null, fallback: string) {
  return value === null ? fallback : `${decimal(value)} tBNB`;
}

function tokens(value: bigint | null, fallback: string) {
  return value === null ? fallback : decimal(value);
}

function parseAmount(text: string) {
  const match = /^(0|[1-9][0-9]{0,6})(?:\.([0-9]{1,18}))?$/.exec(text.trim());
  return match ? BigInt(match[1]) * unit + BigInt((match[2] ?? "").padEnd(18, "0")) : null;
}

function parseWhole(text: string, min: number, max: number) {
  if (!/^[0-9]{1,7}$/.test(text.trim())) return null;
  const n = Number(text.trim());
  return n >= min && n <= max ? n : null;
}

function dateOf(seconds: bigint | null, locale: string, fallback: string) {
  if (seconds === null || seconds <= 0n || seconds > 253402300799n) return fallback;
  return Intl.DateTimeFormat(locale, { timeZone: "UTC", year: "numeric", month: "short", day: "numeric", hour: "2-digit", minute: "2-digit", hourCycle: "h23" })
    .format(Number(seconds) * 1000) + " UTC";
}

/** Accounts with an ID below `xIdMax` were created before this date (X hands out IDs in order). */
function accountBefore(xIdMax: bigint | null, locale: string, fallback: string) {
  if (xIdMax === null || xIdMax <= 0n) return fallback;
  const ms = (xIdMax >> 22n) + xEpochMs;
  return Intl.DateTimeFormat(locale, { timeZone: "UTC", year: "numeric", month: "long", day: "numeric" }).format(Number(ms));
}

/** How old the bonded account is proved to be, as a short tier. */
function ageTier(xIdMax: bigint | null, m: Messages) {
  if (xIdMax === null || xIdMax <= 0n) return m.unknown;
  const ms = Number((xIdMax >> 22n) + xEpochMs);
  const years = (Date.now() - ms) / (365.25 * 864e5);
  return years >= 3 ? m.age3y : years >= 1 ? m.age1y : m.age30d;
}

/** Factory reputationPacked: tier | launches | kept | broken | active | milli-BNB-days kept | milli-BNB vouched kept
 *  | kept with the account on the line. */
function unpackReputation(p: bigint | null) {
  if (p === null) return null;
  const take = (shift: bigint, bits: bigint) => (p >> shift) & ((1n << bits) - 1n);
  return {
    tier: Number(take(0n, 8n)), launches: take(8n, 32n), kept: take(40n, 32n), broken: take(72n, 32n),
    active: take(104n, 32n), bnbDaysMilli: take(136n, 48n), vouchedKeptMilli: take(184n, 56n), keptOnTheLine: p >> 240n,
  };
}

function milli(value: bigint) {
  return decimal(value, 3);
}

function TierBadge({ tier, m }: { tier: number; m: Messages }) {
  const names = [m.tierNew, m.tierProven, m.tierTrusted, m.tierBurned];
  const colors = [moss, night, "#2f6b3a", wax];
  const color = colors[tier] ?? moss;
  return (
    <span style={{ display: "inline-flex", alignItems: "center", gap: 6, padding: "3px 10px", borderRadius: 20, border: `1px solid ${color}`, color, fontWeight: 800, fontSize: 13 }}>
      <svg width="12" height="12" viewBox="0 0 12 12" aria-hidden="true"><circle cx="6" cy="6" r="5" fill={color} /></svg>
      {names[tier] ?? m.unknown}
    </span>
  );
}

function isHash(value: unknown): value is string {
  return typeof value === "string" && hashPattern.test(value);
}

function visibleReceipt(receipt: Submission | null, pendingHash: string | null | undefined) {
  if (isHash(pendingHash) && receipt?.hash !== pendingHash) return { status: "pending", hash: pendingHash } as const;
  return receipt;
}

function waitingOn(receipt: Submission | null) {
  return receipt?.status === "pending" || receipt?.status === "unverified";
}

function errorText(cause: unknown, m: Messages, fallback: string) {
  if (!(cause instanceof Error)) return fallback;
  const known: Record<string, string> = {
    walletUnavailable: m.walletUnavailable, connectWallet: m.connectWallet, wrongChain: m.switchChain,
    walletRejected: m.walletRejected, walletBusy: m.walletBusy, simulationFailed: m.simulationFailed,
    creationFeeChanged: m.feeChanged, factoryUnavailable: m.factoryUnavailable, saltUnavailable: m.saltUnavailable,
    receiptUnavailable: m.receiptError,
  };
  return Object.hasOwn(known, cause.message) ? known[cause.message] : fallback;
}

function Status({ receipt, m }: { receipt: Submission | null; m: Messages }) {
  if (!receipt) return null;
  const words = { success: m.success, pending: m.pending, reverted: m.reverted, unverified: m.unverified };
  return (
    <div role="status" style={{ ...muted, display: "grid", gap: 4 }}>
      <span>{words[receipt.status]}</span>
      {isHash(receipt.hash) && <span style={mono}>{receipt.hash}</span>}
    </div>
  );
}

// ── Bond checks: one headline, then pass / caution / fail lines (borrowed from RugCheck's token report) ──
type Check = { ok: "pass" | "warn" | "fail"; label: string; detail: string };
const checkMark = { pass: "✓", warn: "!", fail: "✕" } as const;
const checkColor = { pass: "#2e6b3f", warn: "#8a5a00", fail: wax } as const;

function BondChecks({ checks, m }: { checks: Check[]; m: Messages }) {
  const passed = checks.filter(c => c.ok === "pass").length;
  return (
    <section aria-label={m.checksTitle} style={{ display: "grid", gap: 8 }}>
      <h3 style={{ margin: 0, fontSize: 16 }}>{m.checksTitle}: {passed} / {checks.length}</h3>
      <ul style={{ listStyle: "none", margin: 0, padding: 0, display: "grid", gap: 6 }}>
        {checks.map(c => (
          <li key={c.label} style={{ display: "grid", gridTemplateColumns: "26px 1fr", gap: 8, alignItems: "start" }}>
            <span aria-hidden="true" style={{ width: 22, height: 22, borderRadius: 11, display: "grid", placeItems: "center", fontWeight: 800, fontSize: 13, color: "#fff", background: checkColor[c.ok] }}>{checkMark[c.ok]}</span>
            <span style={{ display: "grid", gap: 2 }}>
              <span style={{ fontWeight: 700, fontSize: 14 }}><span style={{ position: "absolute", left: -9999 }}>{m["check_" + c.ok]}: </span>{c.label}</span>
              <span style={muted}>{c.detail}</span>
            </span>
          </li>
        ))}
      </ul>
    </section>
  );
}

// ── Bond tier: Tier 1 is the highest, as in team-ranking badges; earned only when every rule passes ──
function TierLine({ tier, checkedAgo, m }: { tier: number; checkedAgo: number | null; m: Messages }) {
  const name = tier === 1 ? m.bondTier1 : tier === 2 ? m.bondTier2 : tier === 3 ? m.bondTier3 : m.bondTierNone;
  const tone = tier === 1 ? "#2e6b3f" : tier === 2 ? night : tier === 3 ? moss : wax;
  return (
    <div style={{ display: "flex", gap: 10, alignItems: "center", flexWrap: "wrap" }}>
      <span style={{ border: `2px solid ${tone}`, color: tone, borderRadius: 999, padding: "4px 12px", fontWeight: 800, fontSize: 14 }}>{name}</span>
      <span style={muted}>{checkedAgo === null ? m.checkedAtLaunch : m.checkedAgo.replace("{n}", String(checkedAgo))}</span>
      <span style={{ ...muted, flexBasis: "100%" }}>{m.tierRules}</span>
    </div>
  );
}

// ── What breaks the bond, in plain words, from this bond's own numbers (the contract's earlyExit / settle) ──
function BreakRules({ unlock, slashPct, stake, vouched, onTheLine, m }:
  { unlock: string; slashPct: string; stake: string; vouched: string; onTheLine: boolean; m: Messages }) {
  const item: CSSProperties = { fontSize: 13 };
  return (
    <section aria-label={m.breakTitle} style={{ borderTop: `1px solid ${rule}`, paddingTop: 10, display: "grid", gap: 6 }}>
      <span style={{ fontWeight: 700, fontSize: 14 }}>{m.breakTitle}</span>
      <p style={{ margin: 0, fontSize: 13 }}>{m.breakOnly.replace("{date}", unlock)}</p>
      <p style={muted}>{m.breakThen}</p>
      <ul style={{ margin: 0, paddingInlineStart: 18, display: "grid", gap: 3 }}>
        <li style={item}>{m.breakSlash.replace("{pct}", slashPct)}</li>
        <li style={item}>{m.breakStake.replace("{stake}", stake).replace("{vouched}", vouched)}</li>
        <li style={item}>{onTheLine ? m.breakNamed : m.breakSealed}</li>
      </ul>
      <p style={muted}>{m.breakKept.replace("{date}", unlock)}</p>
      <p style={muted}>{m.breakLimit}</p>
    </section>
  );
}

// ── What stays private, what is public, whom you trust (borrowed from L2BEAT's privacy pages) ──
function PrivacyBox({ m }: { m: Messages }) {
  const col = (title: string, items: string[]) => (
    <div style={{ display: "grid", gap: 4, alignContent: "start" }}>
      <span style={{ fontWeight: 700, fontSize: 14 }}>{title}</span>
      <ul style={{ margin: 0, paddingInlineStart: 18, display: "grid", gap: 3 }}>{items.map(i => <li key={i} style={{ fontSize: 13 }}>{i}</li>)}</ul>
    </div>
  );
  return (
    <section aria-label={m.privacyTitle} style={{ border: `1px solid ${rule}`, borderRadius: 13, padding: "clamp(15px, 4vw, 22px)", display: "grid", gap: 10 }}>
      <h3 style={{ margin: 0, fontSize: 17 }}>{m.privacyTitle}</h3>
      <div style={columns}>
        {col(m.privateTitle, [m.private1, m.private2, m.private3])}
        {col(m.publicTitle, [m.public1, m.public2, m.public3])}
        {col(m.trustTitle, [m.trust1, m.trust2])}
      </div>
    </section>
  );
}

function Seal({ state, m }: { state: "sealed" | "kept" | "broken" | "open"; m: Messages }) {
  const color = state === "broken" ? wax : state === "kept" ? "#2f6b3a" : night;
  const label = state === "broken" ? m.sealBroken : state === "kept" ? m.sealKept : state === "open" ? m.sealOpen : m.sealSealed;
  return (
    <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
      <svg width="40" height="40" viewBox="0 0 40 40" aria-hidden="true">
        <circle cx="20" cy="20" r="17" fill={color} />
        <circle cx="20" cy="20" r="12" fill="none" stroke={brass} strokeWidth="1.5" strokeDasharray={state === "broken" ? "4 3" : "0"} />
        {state === "broken"
          ? <path d="M13 13 L27 27 M27 13 L13 27" stroke="#fdf6e3" strokeWidth="2.4" strokeLinecap="round" />
          : <path d="M14 21 L18 25 L27 15" stroke="#fdf6e3" strokeWidth="2.4" fill="none" strokeLinecap="round" />}
      </svg>
      <span style={{ fontWeight: 800, fontSize: 15, color }}>{label}</span>
    </div>
  );
}

function Header({ title, intro, m }: { title: string; intro: string; m: Messages }) {
  return (
    <header style={{ color: "#fdf6e3", padding: inset, background: night, borderBlockEnd: `4px solid ${wax}`, display: "flex", justifyContent: "space-between", gap: 16, flexWrap: "wrap" }}>
      <div style={{ flex: "1 1 240px", minWidth: 0 }}>
        <h2 style={{ margin: 0, fontSize: "clamp(24px, 5vw, 38px)", lineHeight: 1.12, letterSpacing: "-0.03em" }}>{title}</h2>
        <p style={{ margin: "9px 0 0", fontSize: 14, color: "#d9d2bf" }}>{intro}</p>
      </div>
      <span style={{ padding: "4px 10px", border: `1px solid ${brass}`, borderRadius: 20, fontSize: 12, whiteSpace: "nowrap", alignSelf: "start" }}>{m.network}</span>
    </header>
  );
}

function Field({ label, hint, children }: { label: string; hint?: string; children: ReactNode }) {
  return (
    <label style={{ display: "grid", gap: 5, minWidth: 0, alignContent: "start" }}>
      <span style={{ fontWeight: 700, fontSize: 14 }}>{label}</span>
      {children}
      {hint && <span style={muted}>{hint}</span>}
    </label>
  );
}

function Divider({ children }: { children: ReactNode }) {
  return <h3 style={{ margin: 0, paddingBlockStart: 13, borderBlockStart: `1px solid ${rule}`, fontSize: 16 }}>{children}</h3>;
}

function Datum({ label, children }: { label: string; children: ReactNode }) {
  return <div style={{ minWidth: 0 }}><dt style={muted}>{label}</dt><dd style={{ ...mono, margin: "3px 0 0" }}>{children}</dd></div>;
}

// ── bond-proof.json from devbond/cli ──────────────────────────────────────
type Bond = { creator: string; commitment: string; xIdMax: string; repId: string; ethosMinScore: number; ethosTimestamp: string; xSource: number; xTimestamp: string; minFollowers: number; minPosts: number; burnedRoot: string; proof: string };

function parseBond(text: string): Bond | null {
  try {
    const j = JSON.parse(text) as Record<string, unknown>;
    const creator = typeof j.creator === "string" ? j.creator : "";
    const commitment = typeof j.commitment === "string" ? j.commitment : "";
    const xIdMax = typeof j.xIdMax === "string" ? j.xIdMax : "";
    const repId = typeof j.repId === "string" ? j.repId : "";
    const proof = typeof j.proof === "string" ? j.proof : "";
    const ethosMinScore = typeof j.ethosMinScore === "number" && Number.isInteger(j.ethosMinScore) ? j.ethosMinScore : 0;
    const ethosTimestamp = typeof j.ethosTimestamp === "string" ? j.ethosTimestamp : "0";
    const burnedRoot = typeof j.burnedRoot === "string" ? j.burnedRoot : "";
    const xSource = j.xSource === 1 ? 1 : 0;
    const xTimestamp = typeof j.xTimestamp === "string" ? j.xTimestamp : "0";
    const count = (v: unknown) => (typeof v === "number" && Number.isInteger(v) && v >= 0 && v <= 4294967295 ? v : -1);
    const minFollowers = j.minFollowers === undefined ? 0 : count(j.minFollowers);
    const minPosts = j.minPosts === undefined ? 0 : count(j.minPosts);
    if (minFollowers < 0 || minPosts < 0 || (xSource === 0 && (minFollowers > 0 || minPosts > 0))) return null;
    if (!hashPattern.test(burnedRoot) || !unsigned.test(xTimestamp) || (xSource === 0 && xTimestamp !== "0")) return null;
    if (ethosMinScore < 0 || ethosMinScore > 2800 || !unsigned.test(ethosTimestamp)) return null;
    if (!addressPattern.test(creator) || !hashPattern.test(commitment) || !unsigned.test(xIdMax) || !hashPattern.test(repId)) return null;
    if (!/^0x([a-f0-9]{2}){1000,40000}$/i.test(proof)) return null;
    return { creator: creator.toLowerCase(), commitment, xIdMax, repId, ethosMinScore, ethosTimestamp, xSource, xTimestamp, minFollowers, minPosts, burnedRoot, proof };
  } catch {
    return null;
  }
}

const initialForm = {
  name: "", symbol: "", meta: "", target: "3", saleHours: "48", bondPct: "10", lockDays: "30", slashPct: "30",
  stake: "0.1", noteSize: "1000", epochHours: "24", rewardPct: "10", privatePct: "70", reveal: "no", bond: "",
  buyTax: "3", sellTax: "5", taxDays: "30", devPct: "0", burnPct: "0", lpPct: "0", devHeld: "yes", potPct: "10",
};
type Form = typeof initialForm;

function draftOf(form: Form) {
  const name = form.name.trim(), symbol = form.symbol.trim();
  const targetRaise = parseAmount(form.target), stake = parseAmount(form.stake), noteSize = parseAmount(form.noteSize);
  const saleHours = parseWhole(form.saleHours, 1, 720), bondPct = parseWhole(form.bondPct, 1, 20);
  const lockDays = parseWhole(form.lockDays, 1, 730), slashPct = parseWhole(form.slashPct, 0, 50);
  const epochHours = parseWhole(form.epochHours, 1, 720), rewardPct = parseWhole(form.rewardPct, 0, 30);
  const privatePct = parseWhole(form.privatePct, 30, 100);
  const buyTax = parseWhole(form.buyTax, 0, 10), sellTax = parseWhole(form.sellTax, 0, 10), taxDays = parseWhole(form.taxDays, 1, 3650);
  const devPct = parseWhole(form.devPct, 0, 70), burnPct = parseWhole(form.burnPct, 0, 70), lpPct = parseWhole(form.lpPct, 0, 70);
  const potPct = parseWhole(form.potPct, 0, 20);
  const bond = parseBond(form.bond);
  if (buyTax === null || sellTax === null || taxDays === null || devPct === null || burnPct === null || lpPct === null || potPct === null
    || privatePct === null || privatePct + devPct + burnPct + lpPct > 100
    || slashPct === null || rewardPct === null || slashPct < rewardPct + 10) return null;
  if (!name || name.length > 64 || !symbol || symbol.length > 16 || targetRaise === null || targetRaise < 10n ** 16n
    || stake === null || noteSize === null || noteSize === 0n || saleHours === null || bondPct === null
    || lockDays === null || slashPct === null || epochHours === null || rewardPct === null || privatePct === null || !bond) return null;
  return {
    name, symbol, meta: form.meta.trim(), targetRaise, stake, noteSize, bond,
    saleDuration: BigInt(saleHours * 3600), bondBps: bondPct * 100, lockDuration: BigInt(lockDays * 86400),
    slashBps: slashPct * 100, epochLength: BigInt(epochHours * 3600), voucherRewardBps: rewardPct * 100, vaultTaxBps: privatePct * 100,
    revealOnBreak: form.reveal === "yes",
    buyTaxBps: buyTax * 100, sellTaxBps: sellTax * 100, taxDuration: taxDays * 86400,
    devTaxBps: devPct * 100, burnTaxBps: burnPct * 100, lpTaxBps: lpPct * 100,
    dividendTaxBps: (100 - privatePct - devPct - burnPct - lpPct) * 100,
    devShareHeld: form.devHeld === "yes", callerPotBps: potPct * 100,
  };
}

export function LauncherConfig({ context, messages: m, host }: ConfigProps) {
  const [form, setForm] = useState<Form>(initialForm);
  const [fee, setFee] = useState<string | null>(null);
  const [prepared, setPrepared] = useState<{ configuration: string; account: string; valueWei: string } | null>(null);
  const [result, setResult] = useState<{ account: string; receipt: Submission } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  const draft = draftOf(form);
  const account = host?.wallet?.account?.toLowerCase() ?? null;
  const wrongChain = host?.wallet?.chainId !== context.identity.chainId;
  const canTransact = context.identity.chainId === supportedChain && !!host?.wallet && !!host?.quote && !!host?.findSalt && !!host?.encode && !!host?.submit;
  const receipt = visibleReceipt(result?.account === account ? result.receipt : null, host?.wallet?.pendingHash);
  const waiting = waitingOn(receipt);
  const finished = receipt?.status === "success";
  const created = finished && typeof receipt?.launcherAddress === "string" && addressPattern.test(receipt.launcherAddress) ? receipt.launcherAddress : null;
  const bondTyped = form.bond.trim() !== "";
  const bond = parseBond(form.bond);
  const creatorMismatch = !!bond && !!account && bond.creator !== account;

  const update = (key: keyof Form, value: string) => {
    setForm(current => ({ ...current, [key]: value }));
    setPrepared(null);
    setError(null);
  };

  async function prepare() {
    if (!canTransact || !draft || lock.current || finished || waiting) return;
    if (!account) { host?.wallet?.connect(); return; }
    if (draft.bond.creator !== account) { setError(m.bondWrongWallet); return; }
    lock.current = true;
    setBusy(true);
    setError(null);
    try {
      if (wrongChain) { await host?.wallet?.switchChain(); return; }
      const quoted = await host?.quote?.();
      if (quoted == null || !unsigned.test(quoted)) { setError(m.feeUnavailable); return; }
      setFee(quoted);
      const salt = await host?.findSalt?.();
      if (!isHash(salt)) { setError(m.saltUnavailable); return; }
      const configuration = host?.encode?.(bondConfig, [{
        name: draft.name, symbol: draft.symbol, meta: draft.meta, salt, targetRaise: draft.targetRaise,
        saleDuration: draft.saleDuration, bondBps: draft.bondBps, lockDuration: draft.lockDuration, slashBps: draft.slashBps,
        noteSize: draft.noteSize, epochLength: draft.epochLength, commitment: BigInt(draft.bond.commitment),
        xIdMax: BigInt(draft.bond.xIdMax), repId: BigInt(draft.bond.repId),
        ethosMinScore: draft.bond.ethosMinScore, ethosTimestamp: BigInt(draft.bond.ethosTimestamp),
        voucherRewardBps: draft.voucherRewardBps, vaultTaxBps: draft.vaultTaxBps, xSource: draft.bond.xSource, xTimestamp: BigInt(draft.bond.xTimestamp),
        minFollowers: draft.bond.minFollowers, minPosts: draft.bond.minPosts,
        revealOnBreak: draft.revealOnBreak,
        buyTaxBps: draft.buyTaxBps, sellTaxBps: draft.sellTaxBps, taxDuration: draft.taxDuration,
        devTaxBps: draft.devTaxBps, burnTaxBps: draft.burnTaxBps, lpTaxBps: draft.lpTaxBps,
        devShareHeld: draft.devShareHeld, callerPotBps: draft.callerPotBps,
        burnedRoot: BigInt(draft.bond.burnedRoot), proof: draft.bond.proof,
      }]);
      if (!configuration) { setError(m.prepareError); return; }
      setPrepared({ configuration, account, valueWei: (BigInt(quoted) + draft.stake).toString() });
    } catch (cause) {
      setError(errorText(cause, m, m.prepareError));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }

  async function confirm() {
    if (!canTransact || !prepared || prepared.account !== account || wrongChain || lock.current || finished || waiting) return;
    lock.current = true;
    setBusy(true);
    setError(null);
    try {
      const r = await host?.submit?.({ kind: "create", configuration: prepared.configuration, valueWei: prepared.valueWei });
      if (r && account) setResult({ account, receipt: r });
      setPrepared(null);
    } catch (cause) {
      setPrepared(null);
      setError(errorText(cause, m, m.submitError));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }

  async function recheck() {
    if (!account || !receipt || !isHash(receipt.hash) || lock.current) return;
    lock.current = true;
    setBusy(true);
    try {
      const r = await host?.checkReceipt?.(receipt.hash);
      if (r) setResult({ account, receipt: r });
    } catch (cause) {
      setError(errorText(cause, m, m.receiptError));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }

  const f = form;
  return (
    <section style={shell} aria-label={m.createTitle}>
      <Header title={m.createTitle} intro={m.createIntro} m={m} />
      <div style={{ ...body, gridTemplateColumns: "repeat(auto-fit, minmax(min(100%, 280px), 1fr))", alignItems: "start" }}>
        <fieldset disabled={busy || waiting || finished} style={{ display: "grid", gap: 14, minWidth: 0, border: 0, padding: 0, margin: 0 }}>
          <Divider>{m.bondSection}</Divider>
          <Field label={m.bondFile} hint={m.bondFileHint}>
            <textarea name="bond" value={f.bond} rows={5} spellCheck={false} style={{ ...input, fontFamily: '"IBM Plex Mono", monospace', fontSize: 12 }}
              onChange={event => update("bond", event.target.value)} />
          </Field>
          {bondTyped && !bond && <p role="alert" style={alert}>{m.bondInvalid}</p>}
          {bond && <p style={muted}>{m.bondAccountBefore} {accountBefore(asUnits(bond.xIdMax), context.locale, m.unknown)} · {ageTier(asUnits(bond.xIdMax), m)}</p>}
          {bond && <p style={muted}>{m.ethosFloor} {bond.ethosMinScore > 0 ? `${m.atLeast} ${bond.ethosMinScore}` : m.ethosNone}</p>}
          {bond && <p style={muted}>{m.trackId} <span style={mono}>{bond.repId.slice(0, 10)}…{bond.repId.slice(-6)}</span> · {m.trackIdHint}</p>}
          {creatorMismatch && <p role="alert" style={alert}>{m.bondWrongWallet}</p>}

          <Divider>{m.tokenSection}</Divider>
          <div style={columns}>
            <Field label={m.name}><input value={f.name} maxLength={64} style={input} onChange={e => update("name", e.target.value)} /></Field>
            <Field label={m.symbol}><input value={f.symbol} maxLength={16} style={input} onChange={e => update("symbol", e.target.value)} /></Field>
          </div>
          <Field label={m.meta} hint={m.metaHint}><input value={f.meta} maxLength={120} style={input} onChange={e => update("meta", e.target.value)} /></Field>

          <Divider>{m.raiseSection}</Divider>
          <div style={columns}>
            <Field label={m.target} hint={m.targetHint}><input value={f.target} inputMode="decimal" style={input} onChange={e => update("target", e.target.value)} /></Field>
            <Field label={m.saleHours}><input value={f.saleHours} inputMode="numeric" style={input} onChange={e => update("saleHours", e.target.value)} /></Field>
          </div>

          <Divider>{m.termsSection}</Divider>
          <div style={columns}>
            <Field label={m.bondPct} hint={m.bondPctHint}><input value={f.bondPct} inputMode="numeric" style={input} onChange={e => update("bondPct", e.target.value)} /></Field>
            <Field label={m.lockDays}><input value={f.lockDays} inputMode="numeric" style={input} onChange={e => update("lockDays", e.target.value)} /></Field>
            <Field label={m.slashPct} hint={m.slashPctHint}><input value={f.slashPct} inputMode="numeric" style={input} onChange={e => update("slashPct", e.target.value)} /></Field>
            <Field label={m.rewardPct} hint={m.rewardPctHint}><input value={f.rewardPct} inputMode="numeric" style={input} onChange={e => update("rewardPct", e.target.value)} /></Field>
            <label style={{ display: "flex", gap: 10, alignItems: "flex-start", minHeight: 44, cursor: "pointer" }}>
              <input type="checkbox" checked={f.reveal === "yes"} style={{ width: 22, height: 22, marginTop: 2 }}
                onChange={e => update("reveal", e.target.checked ? "yes" : "no")} />
              <span style={{ display: "grid", gap: 4 }}><span style={{ fontWeight: 700, fontSize: 14 }}>{m.revealOpt}</span><span style={muted}>{m.revealOptHint}</span></span>
            </label>
            <Field label={m.stake} hint={m.stakeHint}><input value={f.stake} inputMode="decimal" style={input} onChange={e => update("stake", e.target.value)} /></Field>
            <Field label={m.potPct} hint={m.potPctHint}><input value={f.potPct} inputMode="numeric" style={input} onChange={e => update("potPct", e.target.value)} /></Field>
          </div>
          {f.slashPct !== "" && f.rewardPct !== "" && Number(f.slashPct) < Number(f.rewardPct) + 10 && <p role="alert" style={alert}>{m.slashTooLow}</p>}

          <Divider>{m.taxSection}</Divider>
          <div style={columns}>
            <Field label={m.buyTax} hint={m.taxHint}><input value={f.buyTax} inputMode="numeric" style={input} onChange={e => update("buyTax", e.target.value)} /></Field>
            <Field label={m.sellTax} hint={m.taxHint}><input value={f.sellTax} inputMode="numeric" style={input} onChange={e => update("sellTax", e.target.value)} /></Field>
            <Field label={m.taxDays} hint={m.taxDaysHint}><input value={f.taxDays} inputMode="numeric" style={input} onChange={e => update("taxDays", e.target.value)} /></Field>
            <Field label={m.privatePct} hint={m.privatePctHint}><input value={f.privatePct} inputMode="numeric" style={input} onChange={e => update("privatePct", e.target.value)} /></Field>
            <Field label={m.devPct} hint={m.devPctHint}><input value={f.devPct} inputMode="numeric" style={input} onChange={e => update("devPct", e.target.value)} /></Field>
            <Field label={m.burnPct}><input value={f.burnPct} inputMode="numeric" style={input} onChange={e => update("burnPct", e.target.value)} /></Field>
            <Field label={m.lpPct}><input value={f.lpPct} inputMode="numeric" style={input} onChange={e => update("lpPct", e.target.value)} /></Field>
          </div>
          {f.devPct.trim() !== "" && f.devPct.trim() !== "0" && (
            <div role="radiogroup" aria-label={m.devModeTitle} style={{ display: "grid", gap: 8 }}>
              <span style={{ fontWeight: 700, fontSize: 14 }}>{m.devModeTitle}</span>
              {(["yes", "no"] as const).map(v => (
                <label key={v} style={{ display: "flex", gap: 10, alignItems: "flex-start", minHeight: 44, cursor: "pointer" }}>
                  <input type="radio" name="devHeld" checked={f.devHeld === v} style={{ width: 22, height: 22, marginTop: 2 }} onChange={() => update("devHeld", v)} />
                  <span style={{ display: "grid", gap: 4 }}>
                    <span style={{ fontWeight: 700, fontSize: 14 }}>{v === "yes" ? m.devHeld : m.devPaid}</span>
                    <span style={muted}>{v === "yes" ? m.devHeldHint : m.devPaidHint}</span>
                  </span>
                </label>
              ))}
            </div>
          )}
          <p style={muted}>{draft ? m.taxSplitHint.replace("{private}", String(Number(f.privatePct))).replace("{dev}", String(draft.devTaxBps / 100))
            .replace("{flap}", String(draft.dividendTaxBps / 100)) : m.taxSplitBad}</p>
          <details style={{ borderBlockStart: `1px solid ${rule}`, paddingBlockStart: 12 }}>
            <summary style={{ cursor: "pointer", fontWeight: 700, fontSize: 14 }}>{m.vaultSection}</summary>
            <div style={{ ...columns, marginBlockStart: 10 }}>
              <Field label={m.noteSize}><input value={f.noteSize} inputMode="decimal" style={input} onChange={e => update("noteSize", e.target.value)} /></Field>
              <Field label={m.epochHours}><input value={f.epochHours} inputMode="numeric" style={input} onChange={e => update("epochHours", e.target.value)} /></Field>
            </div>
          </details>
        </fieldset>

        <aside style={{ background: "#efe7d4", border: `1px solid ${rule}`, borderRadius: 12, padding: "clamp(15px, 3vw, 22px)", display: "grid", gap: 14 }}>
          <Seal state={draft ? "sealed" : "open"} m={m} />
          <dl style={{ margin: 0, display: "grid", gap: 12 }}>
            <Datum label={m.token}>{draft ? `${draft.name} (${draft.symbol})` : m.unknown}</Datum>
            <Datum label={m.target}>{draft ? bnb(draft.targetRaise, m.unknown) : m.unknown}</Datum>
            <Datum label={m.bondPct}>{draft ? `${draft.bondBps / 100}% · ${Number(draft.lockDuration) / 86400} ${m.days}` : m.unknown}</Datum>
            <Datum label={m.ifBroken}>{draft ? `${draft.slashBps / 100}% ${m.ofEachSale} · ${bnb(draft.stake, m.unknown)} ${m.toVault}` : m.unknown}</Datum>
            <Datum label={m.taxSection}>{draft ? `${draft.buyTaxBps / 100}% / ${draft.sellTaxBps / 100}% · ${draft.taxDuration / 86400} ${m.days}` : m.unknown}</Datum>
            {fee && <Datum label={m.creationFee}>{bnb(asUnits(fee), m.unknown)}</Datum>}
          </dl>
          <p style={muted}>{m.splitNote}</p>
          {error && <p role="alert" style={alert}>{error}</p>}
          <Status receipt={receipt} m={m} />
          {created && (
            <>
              <dl style={{ margin: 0 }}><Datum label={m.launcher}>{created}</Datum></dl>
              {host?.openLauncher && <button type="button" style={button()} onClick={() => host?.openLauncher?.(created)}>{m.openLauncher}</button>}
            </>
          )}
          {waiting && host?.checkReceipt && <button type="button" disabled={busy} style={button(busy)} onClick={() => void recheck()}>{m.checkReceipt}</button>}
          {!waiting && !finished && (
            canTransact ? (
              <button type="button" disabled={busy || !draft} style={button(busy || !draft)}
                onClick={prepared && prepared.account === account && !wrongChain ? () => void confirm() : () => void prepare()}>
                {busy ? m.working : !account ? m.connectWallet : wrongChain ? m.switchChain
                  : prepared && prepared.account === account ? `${m.confirmCreation} · ${bnb(asUnits(prepared.valueWei), m.unknown)}` : m.prepareCreation}
              </button>
            ) : <p style={muted}>{draft ? m.reviewOnly : m.draftIncomplete}</p>
          )}
        </aside>
      </div>
    </section>
  );
}

export function Launcher({ context, messages: m, host }: DetailProps) {
  const [amount, setAmount] = useState("");
  const [vouchAmount, setVouchAmount] = useState("");
  const [review, setReview] = useState<{ action: Action; account: string; valueWei?: string } | null>(null);
  const [result, setResult] = useState<{ account: string; action?: Action; receipt: Submission } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const lock = useRef(false);
  const { launcherAddress, snapshot: s, identity, locale } = context;

  // timeline = phase | saleDeadline << 8 | unlockAt << 72
  const timeline = asUnits(s?.timeline);
  const mask64 = (1n << 64n) - 1n;
  const phase = timeline === null ? null : timeline & 0xffn; // 0 BONDED (raise open), 1 LAUNCHED (sealed), 2 KEPT, 3 BROKEN, 4 FAILED
  const raised = asUnits(s?.raised), target = asUnits(s?.target);
  const deadline = timeline === null ? null : (timeline >> 8n) & mask64;
  const unlockAt = timeline === null ? null : (timeline >> 72n) & mask64;
  const ethosMin = timeline === null ? null : Number((timeline >> 136n) & 0xffffn);
  const rewardBps = timeline === null ? null : (timeline >> 152n) & 0xffffn;
  const noPost = timeline !== null && ((timeline >> 168n) & 0xffn) === 1n;
  const onTheLine = timeline !== null && ((timeline >> 176n) & 1n) === 1n;
  const bondTier = timeline === null ? null : Number((timeline >> 177n) & 3n);
  const minFollowers = timeline === null ? null : Number((timeline >> 179n) & 0xffffffffn);
  const minPosts = timeline === null ? null : Number((timeline >> 211n) & 0xffffn);
  const checkedDay = timeline === null ? null : Number(timeline >> 227n);
  const checkedAgo = checkedDay === null || checkedDay === 0 ? null : Math.max(0, Math.floor((Date.now() / 1000 - (1704067200 + checkedDay * 86400)) / 86400));
  const now = BigInt(Math.floor(Date.now() / 1000));
  const raiseOpen = phase === 0n && deadline !== null && now < deadline;
  const raiseMissed = (phase === 0n && deadline !== null && now >= deadline) || phase === 4n;
  const unlocked = phase === 1n && unlockAt !== null && now >= unlockAt;
  const seal = phase === 3n ? "broken" : phase === 2n ? "kept" : phase === 1n || phase === 0n ? "sealed" : "open";
  const progress = raised !== null && target !== null && target > 0n ? Number((raised * 10_000n) / target) / 100 : null;
  const contributed = asUnits(s?.contributed);
  const claimedTokens = asUnits(s?.claimed);
  const backerPool = asUnits(s?.backerPool);
  const myShare = contributed !== null && backerPool !== null && target !== null && target > 0n ? (contributed * backerPool) / target : null;
  const claimableNow = myShare !== null && claimedTokens !== null ? myShare - claimedTokens : null;
  const revealedXId = asUnits(s?.revealedXId);
  const rep = unpackReputation(asUnits(s?.reputation));
  const stakeWei = asUnits(s?.stake), vouchedWei = asUnits(s?.vouched), myVouch = asUnits(s?.myVouch);
  const slashBps = asUnits(s?.slashBps) === null ? null : Number(asUnits(s?.slashBps));
  const atRisk = (phase === 0n || phase === 1n) && stakeWei !== null && vouchedWei !== null ? stakeWei + vouchedWei : null;
  // vouching closes when the raise fills, so every voucher carries the whole lock
  const vouchOpen = raiseOpen;
  const bondTok = asUnits(s?.bondTokens);
  const rewardPool = bondTok !== null && rewardBps !== null ? bondTok * rewardBps / 10000n : null;
  const myReward = rewardPool !== null && myVouch !== null && vouchedWei !== null && vouchedWei > 0n ? rewardPool * myVouch / vouchedWei : null;
  const isCreator = !!s?.creator && host?.wallet?.account?.toLowerCase() === s.creator.toLowerCase();
  const vouchWei = parseAmount(vouchAmount);

  const canTransact = identity.chainId === supportedChain && !!host?.wallet && !!host?.submit;
  const account = host?.wallet?.account?.toLowerCase() ?? null;
  const wrongChain = host?.wallet?.chainId !== identity.chainId;
  const current = result?.account === account ? result : null;
  const receipt = visibleReceipt(current?.receipt ?? null, host?.wallet?.pendingHash);
  const waiting = waitingOn(receipt);
  const inputWei = parseAmount(amount);
  const left = raised !== null && target !== null ? target - raised : null;
  const options: Record<Action, { enabled: boolean; label: string }> = {
    contribute: { enabled: raiseOpen && inputWei !== null && inputWei > 0n && left !== null && inputWei <= left, label: m.contribute },
    claim: { enabled: phase !== null && phase >= 1n && phase <= 3n && claimableNow !== null && claimableNow > 0n, label: m.claim },
    refund: { enabled: raiseMissed && contributed !== null && contributed > 0n, label: m.refund },
    settle: { enabled: unlocked, label: m.settle },
    vouch: { enabled: vouchOpen && !isCreator && vouchWei !== null && vouchWei > 0n, label: m.vouch },
    withdrawVouch: { enabled: (phase === 2n || raiseMissed) && myVouch !== null && myVouch > 0n, label: m.withdrawVouch },
  };
  const ready = (a: Action) => options[a].enabled && !(receipt?.status === "success" && current?.action === a && a !== "contribute" && a !== "vouch");

  function start(action: Action) {
    if (!canTransact || !account || wrongChain || !ready(action) || waiting || lock.current) return;
    setError(null);
    setReview({ action, account, ...(action === "contribute" ? { valueWei: inputWei?.toString() } : action === "vouch" ? { valueWei: vouchWei?.toString() } : {}) });
  }

  async function confirm() {
    if (!review || !canTransact || !ready(review.action) || waiting || lock.current || wrongChain || account !== review.account) return;
    lock.current = true;
    setBusy(true);
    setError(null);
    try {
      const { action, valueWei } = review;
      const r = await host?.submit?.({ kind: "action", action, ...(valueWei === undefined ? {} : { valueWei }) });
      if (r) {
        setResult({ account: review.account, action, receipt: r });
        if (r.status === "success") { if (action === "contribute") setAmount(""); if (action === "vouch") setVouchAmount(""); host?.refresh?.(); }
      }
    } catch (cause) {
      setError(errorText(cause, m, m.submitError));
    } finally {
      setReview(null);
      lock.current = false;
      setBusy(false);
    }
  }

  async function recheck() {
    if (!account || !receipt || !isHash(receipt.hash) || lock.current) return;
    lock.current = true;
    setBusy(true);
    try {
      const r = await host?.checkReceipt?.(receipt.hash);
      if (r) { setResult({ account, action: current?.action, receipt: r }); if (r.status === "success") host?.refresh?.(); }
    } catch (cause) {
      setError(errorText(cause, m, m.receiptError));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }

  async function switchChain() {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    try { await host?.wallet?.switchChain(); } catch (cause) { setError(errorText(cause, m, m.walletUnavailable)); }
    finally { lock.current = false; setBusy(false); }
  }

  const ageYears = (() => { const t = ageTier(asUnits(s?.xIdMax), m); return t === m.age3y ? 3 : t === m.age1y ? 1 : 0; })();
  const checks: Check[] = [
    { ok: "pass", label: m.chkAccount, detail: noPost ? m.chkAccountSession : m.chkAccountPost },
    { ok: ageYears >= 1 ? "pass" : "warn", label: m.chkAge, detail: ageTier(asUnits(s?.xIdMax), m) },
    rep === null ? { ok: "warn", label: m.chkRecord, detail: m.unknown }
      : rep.tier === 3 ? { ok: "fail", label: m.chkRecord, detail: m.tierBurned }
      : { ok: rep.tier >= 1 ? "pass" : "warn", label: m.chkRecord, detail: `${[m.tierNew, m.tierProven, m.tierTrusted][rep.tier] ?? m.unknown} · ${rep.kept.toString()} ${m.chkKept}` },
    { ok: atRisk !== null && atRisk > 0n ? "pass" : "warn", label: m.chkRisk, detail: atRisk !== null ? bnb(atRisk, m.unknown) : m.chkRiskNone },
    { ok: vouchedWei !== null && vouchedWei > 0n ? "pass" : "warn", label: m.chkVouch, detail: vouchedWei !== null && vouchedWei > 0n ? bnb(vouchedWei, m.unknown) : m.chkVouchNone },
    { ok: onTheLine ? "pass" : "warn", label: m.chkLine, detail: onTheLine ? m.ifBrokenNamed : m.ifBrokenSealed },
    ...(minFollowers !== null && (minFollowers > 0 || (minPosts ?? 0) > 0)
      ? [{ ok: (minFollowers >= 100 && (minPosts ?? 0) >= 100 ? "pass" : "warn") as Check["ok"], label: m.chkActive, detail: `${m.atLeast} ${minFollowers} ${m.followersWord} · ${m.atLeast} ${minPosts} ${m.postsWord}` }]
      : []),
    ...(ethosMin !== null && ethosMin > 0 ? [{ ok: "pass" as const, label: m.chkEthos, detail: `${m.atLeast} ${ethosMin}` }] : []),
  ];

  const story = seal === "broken" ? (revealedXId !== null && revealedXId > 0n ? m.storyBroken : m.storyBrokenSealed) : seal === "kept" ? m.storyKept : phase === 1n ? m.storySealed
    : raiseMissed ? m.storyMissed : m.storyRaise;

  return (
    <section style={shell} aria-label={m.detailTitle}>
      <Header title={m.detailTitle} intro={m.detailIntro} m={m} />
      <div style={body}>
        {!launcherAddress ? <p role="status" style={muted}>{m.noInstance}</p> : (
          <>
            <div style={{ border: `1px solid ${rule}`, borderRadius: 13, padding: "clamp(15px, 4vw, 24px)", background: "#efe7d4", display: "grid", gap: 12 }}>
              <Seal state={seal} m={m} />
              <p style={{ margin: 0, fontSize: 15 }}>{story}</p>
              {bondTier !== null && <TierLine tier={bondTier} checkedAgo={checkedAgo} m={m} />}
              {(phase === 0n || phase === 1n) && (
                <BreakRules
                  unlock={phase !== null && phase >= 1n ? dateOf(unlockAt, locale, m.unknown)
                    : m.breakUnlockLater}
                  slashPct={slashBps === null ? m.unknown : String(slashBps / 100)}
                  stake={bnb(stakeWei, m.unknown)} vouched={bnb(vouchedWei, m.unknown)} onTheLine={onTheLine} m={m} />
              )}
              {timeline !== null && <BondChecks checks={checks} m={m} />}
              {timeline !== null && (
                <p style={muted}><strong>{m.devControls}:</strong> {m.devControlsText.replace("{date}", phase !== null && phase >= 1n ? dateOf(unlockAt, locale, m.unknown) : m.unlockAfterLaunch)}</p>
              )}
              <dl style={{ ...columns, margin: 0 }}>
                <Datum label={m.bondAccountBefore}>{accountBefore(asUnits(s?.xIdMax), locale, m.unknown)}</Datum>
                <Datum label={m.bondTokens}>{tokens(asUnits(s?.bondTokens), m.notYet)}</Datum>
                <Datum label={m.provenAge}>{ageTier(asUnits(s?.xIdMax), m)}</Datum>
                <Datum label={m.ethosFloor}>{ethosMin === null ? m.unknown : ethosMin > 0 ? `${m.atLeast} ${ethosMin}` : m.ethosNone}</Datum>
                <Datum label={m.ifBroken}>{timeline === null ? m.unknown : onTheLine ? m.ifBrokenNamed : m.ifBrokenSealed}</Datum>
                <Datum label={m.xProof}>{timeline === null ? m.unknown : noPost ? m.xProofSession : m.xProofPost}</Datum>
                <Datum label={m.voucherReward}>{rewardBps === null ? m.unknown : `${Number(rewardBps) / 100}% · ${tokens(rewardPool, m.unknown)}`}</Datum>
                <Datum label={m.stake}>{bnb(stakeWei, m.unknown)}</Datum>
                {atRisk !== null && <Datum label={m.atRisk}>{bnb(atRisk, m.unknown)}</Datum>}
                {phase !== null && phase >= 1n && <Datum label={m.unlockAt}>{dateOf(unlockAt, locale, m.unknown)}</Datum>}
              </dl>
              {seal === "broken" && revealedXId !== null && revealedXId > 0n && (
                <div style={{ border: `1px dashed ${wax}`, borderRadius: 8, padding: 10, display: "grid", gap: 4 }}>
                  <span style={{ ...alert, fontSize: 14 }}>{m.revealedTitle}</span>
                  <span style={mono}>x.com/i/user/{revealedXId.toString()}</span>
                  <span style={muted}>{m.revealedHint}</span>
                </div>
              )}
            </div>

            <PrivacyBox m={m} />

            <section aria-label={m.trackTitle} style={{ border: `1px solid ${rule}`, borderRadius: 13, padding: "clamp(15px, 4vw, 22px)", display: "grid", gap: 10 }}>
              <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", flexWrap: "wrap", gap: 8 }}>
                <h3 style={{ margin: 0, fontSize: 17 }}>{m.trackTitle}</h3>
                {rep && <TierBadge tier={rep.tier} m={m} />}
              </div>
              <p style={muted}>{m.trackIntro}</p>
              {rep && (
                <dl style={{ ...columns, margin: 0 }}>
                  <Datum label={m.trackKept}>{rep.kept.toString()}</Datum>
                  <Datum label={m.trackBroken}>{rep.broken.toString()}</Datum>
                  <Datum label={m.trackActive}>{rep.active.toString()}</Datum>
                  <Datum label={m.trackBnbDays}>{milli(rep.bnbDaysMilli)}</Datum>
                  <Datum label={m.trackVouchedKept}>{milli(rep.vouchedKeptMilli)} tBNB</Datum>
                  <Datum label={m.trackOnTheLine}>{rep.keptOnTheLine.toString()}</Datum>
                </dl>
              )}
              <p style={muted}>{m.tierRule}</p>
            </section>

            <div style={{ display: "grid", gap: 6 }}>
              <div style={{ display: "flex", justifyContent: "space-between", flexWrap: "wrap", gap: 8 }}>
                <span style={{ fontWeight: 700 }}>{m.raised} {bnb(raised, m.unknown)}</span>
                <span style={muted}>{m.target} {bnb(target, m.unknown)}</span>
              </div>
              {progress !== null && (
                <div role="progressbar" aria-label={m.raised} aria-valuenow={progress} aria-valuemin={0} aria-valuemax={100}
                  style={{ height: 9, background: "#e2d8c1", borderRadius: 8, overflow: "hidden" }}>
                  <div style={{ background: night, width: Math.min(progress, 100) + "%", height: "100%" }} />
                </div>
              )}
              {phase === 0n && <p style={muted}>{m.saleEnds} {dateOf(deadline, locale, m.unknown)}</p>}
              {phase === 1n && unlockAt !== null && now >= unlockAt && <p style={muted}>{m.releaseWaiting}</p>}
            </div>

            {canTransact && (
              <section style={{ display: "grid", gap: 12, borderBlockStart: `1px solid ${rule}`, paddingBlockStart: 16 }} aria-label={m.participation}>
                <h3 style={{ margin: 0, fontSize: 17 }}>{m.participation}</h3>
                {account && (
                  <dl style={{ ...columns, margin: 0 }}>
                    <Datum label={m.myContribution}>{bnb(contributed, m.unknown)}</Datum>
                    <Datum label={m.myVouch}>{bnb(myVouch, m.unknown)}</Datum>
                    {myVouch !== null && myVouch > 0n && <Datum label={m.myReward}>{tokens(myReward, m.unknown)}</Datum>}
                    <Datum label={m.vouchedTotal}>{bnb(vouchedWei, m.unknown)}</Datum>
                    {phase !== null && phase >= 1n && phase <= 3n && <Datum label={m.myTokens}>{tokens(claimableNow, m.unknown)}</Datum>}
                  </dl>
                )}
                {raiseOpen && (
                  <Field label={m.amount} hint={m.amountHint}>
                    <input value={amount} inputMode="decimal" maxLength={26} disabled={busy || waiting} style={input}
                      onChange={e => { setAmount(e.target.value); setReview(null); setError(null); }} />
                  </Field>
                )}
                {vouchOpen && !isCreator && (
                  <Field label={m.vouchAmount} hint={m.vouchHint}>
                    <input value={vouchAmount} inputMode="decimal" maxLength={26} disabled={busy || waiting} style={input}
                      onChange={e => { setVouchAmount(e.target.value); setReview(null); setError(null); }} />
                  </Field>
                )}
                {review && (
                  <div style={{ border: `1px solid ${rule}`, borderRadius: 8, padding: 12, display: "grid", gap: 10 }}>
                    <h4 style={{ margin: 0 }}>{options[review.action].label}</h4>
                    {review.action === "contribute" && <p style={muted}>{m.contributeReview}</p>}
                    {review.action === "settle" && <p style={muted}>{m.settleReview}</p>}
                    {review.action === "vouch" && <p style={muted}>{m.vouchReview}</p>}
                    {review.valueWei && <p style={mono}>{bnb(asUnits(review.valueWei), m.unknown)}</p>}
                    <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
                      <button type="button" disabled={busy} style={button(busy)} onClick={() => void confirm()}>{busy ? m.working : m.confirmTransaction}</button>
                      <button type="button" disabled={busy} style={button(busy, true)} onClick={() => setReview(null)}>{m.back}</button>
                    </div>
                  </div>
                )}
                {!review && !waiting && (
                  <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
                    {!account ? <button type="button" style={button()} onClick={() => host?.wallet?.connect()}>{m.connectWallet}</button>
                      : wrongChain ? <button type="button" disabled={busy} style={button(busy)} onClick={() => void switchChain()}>{m.switchChain}</button>
                      : (["contribute", "vouch", "claim", "refund", "withdrawVouch", "settle"] as const)
                        .filter(a => a === "contribute" ? raiseOpen : a === "vouch" ? vouchOpen && !isCreator : ready(a)).map(a => (
                        <button key={a} type="button" disabled={busy || !ready(a)} style={button(busy || !ready(a))} onClick={() => start(a)}>{options[a].label}</button>
                      ))}
                  </div>
                )}
                {error && <p role="alert" style={alert}>{error}</p>}
                <Status receipt={receipt} m={m} />
                <div style={{ display: "flex", gap: 8, flexWrap: "wrap" }}>
                  {waiting && host?.checkReceipt && <button type="button" disabled={busy} style={button(busy)} onClick={() => void recheck()}>{m.checkReceipt}</button>}
                  {host?.refresh && <button type="button" disabled={busy} style={button(busy, true)} onClick={() => host?.refresh?.()}>{m.refresh}</button>}
                </div>
              </section>
            )}
            <details style={{ borderBlockStart: `1px solid ${rule}`, paddingBlockStart: 12 }}>
              <summary style={{ fontWeight: 700, cursor: "pointer" }}>{m.howTitle}</summary>
              <ol style={{ margin: "10px 0 0", paddingInlineStart: 20, display: "grid", gap: 6, fontSize: 14 }}>
                <li>{m.how1}</li><li>{m.how2}</li><li>{m.how3}</li><li>{m.how4}</li><li>{m.howTrack}</li><li>{m.howEthos}</li><li>{m.howBurned}</li><li>{m.howVouch}</li><li>{m.howNoPost}</li><li>{m.howLimit}</li>
              </ol>
            </details>
            <details style={{ borderBlockStart: `1px solid ${rule}`, paddingBlockStart: 12 }}>
              <summary style={{ fontWeight: 700, cursor: "pointer" }}>{m.contracts}</summary>
              <dl style={{ margin: "12px 0 0", display: "grid", gap: 12 }}>
                <Datum label={m.factory}>{identity.factoryAddress}</Datum>
                <Datum label={m.launcher}>{launcherAddress}</Datum>
                {s?.creator && <Datum label={m.creator}>{s.creator}</Datum>}
                {s?.vault && addressPattern.test(s.vault) && <Datum label={m.vault}>{s.vault}</Datum>}
              </dl>
            </details>
          </>
        )}
      </div>
    </section>
  );
}
