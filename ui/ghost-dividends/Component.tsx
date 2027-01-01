"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { ArrowRight, Eye, EyeOff, Ghost, KeyRound, RefreshCcw, Send, ShieldCheck, Timer, Wallet } from "lucide-react";
import { encodeAbiParameters, encodePacked, isAddress, keccak256, toBytes, toHex, type Hex } from "viem";
import type { Address, VaultComponentProps } from "@/src/sdk";
import { erc20Abi, formatTokenAmount, handleTxError, readTaxVaultHostContext, useFlapSdk } from "@/src/sdk";
import {
  AddressLink,
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  CopyButton,
  Countdown,
  DetailTile,
  Input,
  Metric,
  StatusBadge,
  TxButton,
  type TxButtonState,
} from "@/src/ui";
import { ghostVaultAbi, triggerServiceAbi } from "./VaultABI";

// ─────────────────────────────────────────────────────────────────────────────
// Ghost ring signer: BN254 G1 in plain BigInt, mirrors GhostRing.sol.
// A linkable ring signature is a Fiat–Shamir zero-knowledge OR-proof:
// "I own one of these notes", without saying which. No WASM, no workers.
// ─────────────────────────────────────────────────────────────────────────────

const FP = 21888242871839275222246405745257275088696311157297823662689037894645226208583n;
const FN = 21888242871839275222246405745257275088548364400416034343698204186575808495617n;
type Pt = { x: bigint; y: bigint };
type Jac = { X: bigint; Y: bigint; Z: bigint };
const GEN: Pt = { x: 1n, y: 2n };
const JINF: Jac = { X: 1n, Y: 1n, Z: 0n };
const md = (a: bigint, m: bigint) => {
  const r = a % m;
  return r >= 0n ? r : r + m;
};

function invMod(a: bigint, m: bigint): bigint {
  let [r0, r1] = [md(a, m), m];
  let [s0, s1] = [1n, 0n];
  while (r1 !== 0n) {
    const q = r0 / r1;
    [r0, r1] = [r1, r0 - q * r1];
    [s0, s1] = [s1, s0 - q * s1];
  }
  return md(s0, m);
}

const toJac = (p: Pt): Jac => (p.x === 0n && p.y === 0n ? JINF : { X: p.x, Y: p.y, Z: 1n });

function fromJac(j: Jac): Pt {
  if (j.Z === 0n) return { x: 0n, y: 0n };
  const zi = invMod(j.Z, FP);
  const zi2 = (zi * zi) % FP;
  return { x: (j.X * zi2) % FP, y: (j.Y * zi2 * zi) % FP };
}

function jDbl(p: Jac): Jac {
  if (p.Z === 0n || p.Y === 0n) return JINF;
  const A = (p.X * p.X) % FP;
  const B = (p.Y * p.Y) % FP;
  const C = (B * B) % FP;
  const D = md(2n * (md((p.X + B) * (p.X + B), FP) - A - C), FP);
  const E = (3n * A) % FP;
  const X3 = md(E * E - 2n * D, FP);
  return { X: X3, Y: md(E * (D - X3) - 8n * C, FP), Z: (2n * p.Y * p.Z) % FP };
}

function jAdd(p: Jac, q: Jac): Jac {
  if (p.Z === 0n) return q;
  if (q.Z === 0n) return p;
  const z1 = (p.Z * p.Z) % FP;
  const z2 = (q.Z * q.Z) % FP;
  const u1 = (p.X * z2) % FP;
  const u2 = (q.X * z1) % FP;
  const s1 = (p.Y * q.Z * z2) % FP;
  const s2 = (q.Y * p.Z * z1) % FP;
  if (u1 === u2) return s1 === s2 ? jDbl(p) : JINF;
  const h = md(u2 - u1, FP);
  const i = (4n * h * h) % FP;
  const j = (h * i) % FP;
  const r = md(2n * (s2 - s1), FP);
  const v = (u1 * i) % FP;
  const X3 = md(r * r - j - 2n * v, FP);
  return { X: X3, Y: md(r * (v - X3) - 2n * s1 * j, FP), Z: md((md((p.Z + q.Z) * (p.Z + q.Z), FP) - z1 - z2) * h, FP) };
}

function jMul(p: Jac, k: bigint): Jac {
  let r = JINF;
  let a = p;
  let e = md(k, FN);
  while (e > 0n) {
    if (e & 1n) r = jAdd(r, a);
    a = jDbl(a);
    e >>= 1n;
  }
  return r;
}

const ptMul = (p: Pt, k: bigint) => fromJac(jMul(toJac(p), k));
const mulAdd = (a: Pt, s: bigint, b: Pt, c: bigint) => fromJac(jAdd(jMul(toJac(a), s), jMul(toJac(b), c)));

function powMod(b: bigint, e: bigint, m: bigint): bigint {
  let r = 1n;
  let x = md(b, m);
  let k = e;
  while (k > 0n) {
    if (k & 1n) r = (r * x) % m;
    x = (x * x) % m;
    k >>= 1n;
  }
  return r;
}

const H_DOMAIN = keccak256(toBytes("GhostDividends.H.v1"));

// Each round's base point is fixed in advance, so claims for future rounds can be signed now.
function epochBase(chainId: bigint, vault: Address, epoch: bigint): Pt {
  const seed = keccak256(
    encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }, { type: "address" }, { type: "uint256" }], [H_DOMAIN, chainId, vault, epoch]),
  );
  for (let ctr = 0n; ctr < 256n; ctr++) {
    const x = BigInt(keccak256(encodePacked(["bytes32", "uint256"], [seed, ctr]))) % FP;
    const rhs = md(x * x * x + 3n, FP);
    let y = powMod(rhs, (FP + 1n) / 4n, FP);
    if ((y * y) % FP === rhs) {
      if (y > FP - y) y = FP - y;
      return { x, y };
    }
  }
  throw new Error("hashToCurve failed");
}

const KEY_DOMAIN = keccak256(toBytes("GhostDividends.key.v1"));
const CLAIM_DOMAIN = keccak256(toBytes("GhostDividends.claim.v1"));
const NONCE_DOMAIN = keccak256(toBytes("GhostDividends.nonce.v1"));

function noteSecret(master: Hex, vault: Address, index: bigint): bigint {
  for (let ctr = 0n; ; ctr++) {
    const x =
      BigInt(
        keccak256(
          encodeAbiParameters(
            [{ type: "bytes32" }, { type: "bytes32" }, { type: "address" }, { type: "uint256" }, { type: "uint256" }],
            [KEY_DOMAIN, master, vault, index, ctr],
          ),
        ),
      ) % FN;
    if (x !== 0n) return x;
  }
}

function claimMessage(chainId: bigint, vault: Address, epoch: bigint, ring: bigint[], recipient: Address, fee: bigint): Hex {
  const ringHash = keccak256(encodePacked(ring.map(() => "uint256" as const), ring));
  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint256" }, { type: "address" }, { type: "uint256" }, { type: "bytes32" }, { type: "address" }, { type: "uint256" }],
      [CLAIM_DOMAIN, chainId, vault, epoch, ringHash, recipient, fee],
    ),
  );
}

function challenge(m: Hex, I: Pt, L: Pt, R: Pt): bigint {
  // Strong Fiat–Shamir: the key image is hashed into every challenge, as GhostRing.sol does.
  return BigInt(keccak256(encodePacked(["bytes32", "uint256", "uint256", "uint256", "uint256", "uint256", "uint256"], [m, I.x, I.y, L.x, L.y, R.x, R.y]))) % FN;
}

function nonce(x: bigint, m: Hex, tag: bigint): bigint {
  const v =
    BigInt(keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }, { type: "bytes32" }, { type: "uint256" }], [NONCE_DOMAIN, x, m, tag]))) % FN;
  return v === 0n ? 1n : v;
}

function signRing(m: Hex, ring: Pt[], pi: number, x: bigint, H: Pt) {
  const n = ring.length;
  const I = ptMul(H, x);
  const c: bigint[] = new Array(n);
  const s: bigint[] = new Array(n);
  const alpha = nonce(x, m, BigInt(n));
  c[(pi + 1) % n] = challenge(m, I, ptMul(GEN, alpha), ptMul(H, alpha));
  for (let k = 1; k < n; k++) {
    const i = (pi + k) % n;
    s[i] = nonce(x, m, BigInt(i) + 1000n);
    c[(i + 1) % n] = challenge(m, I, mulAdd(GEN, s[i], ring[i], c[i]), mulAdd(H, s[i], I, c[i]));
  }
  s[pi] = md(alpha - c[pi] * x, FN);
  return { c0: c[0], s, keyImage: I };
}

function freshGhostKey(): Hex {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return toHex(bytes);
}

function randomIndex(max: number): number {
  const buf = new Uint32Array(1);
  crypto.getRandomValues(buf);
  return buf[0] % max;
}

// ─────────────────────────────────────────────────────────────────────────────
// Relayer: pays the claim gas so the payout wallet never needs BNB first.
// It only sees what the chain will see anyway; it can't change the recipient.
// ─────────────────────────────────────────────────────────────────────────────


type StatusTuple = readonly [bigint, bigint, bigint, bigint, bigint, bigint, bigint, bigint];
type NotesTuple = readonly [readonly Address[], readonly bigint[], readonly bigint[], readonly bigint[], readonly bigint[]];
type EpochTuple = readonly [bigint, bigint, bigint, bigint, bigint, bigint, bigint, bigint];

interface NoteRow {
  id: bigint;
  owner: Address;
  activeFrom: bigint;
  exitEpoch: bigint;
  px: bigint;
  py: bigint;
}

interface MyNote extends NoteRow {
  index: number; // position among the owner's notes = ghost key index
  keyMatches: boolean;
  claimed: boolean;
}

const NOT_EXITED = 4294967295n;
const PAGE = 200n;
const RING_TARGET = 16;

export default function GhostDividendsVault(_props: VaultComponentProps) {
  const sdk = useFlapSdk();
  const { context, i18n } = sdk;
  const t = i18n.t;
  const host = readTaxVaultHostContext(context.host);
  const vault = context.vaultAddress as Address;

  const [status, setStatus] = useState<StatusTuple | null>(null);
  const [noteSize, setNoteSize] = useState<bigint>(0n);
  const [notes, setNotes] = useState<NoteRow[]>([]);
  const [myIds, setMyIds] = useState<bigint[]>([]);
  const [claimH, setClaimH] = useState<Pt | null>(null);
  const [balance, setBalance] = useState<bigint>(0n);
  const [allowance, setAllowance] = useState<bigint>(0n);
  const [usedImages, setUsedImages] = useState<Record<string, boolean>>({});
  const [relayerFee, setRelayerFee] = useState<bigint | null>(null);

  const [ghostKey, setGhostKey] = useState("");
  const [newKeyShown, setNewKeyShown] = useState<Hex | null>(null);
  const [noteCountInput, setNoteCountInput] = useState("1");
  const [recipient, setRecipient] = useState("");
  const [useRelayer, setUseRelayer] = useState(true);
  const [ticket, setTicket] = useState<string | null>(null);
  const [autoRounds, setAutoRounds] = useState("6");
  const [autoQueue, setAutoQueue] = useState<{ epoch: string; kx: string }[] | null>(null);
  const [autoBusy, setAutoBusy] = useState(false);
  const [autoProgress, setAutoProgress] = useState<string | null>(null);
  const [failedTriggerId, setFailedTriggerId] = useState<bigint | null>(null);
  const [retrying, setRetrying] = useState(false);
  const [triggerBooked, setTriggerBooked] = useState(false);
  const [totalIn, setTotalIn] = useState<bigint | null>(null);
  const [totalOut, setTotalOut] = useState<bigint | null>(null);
  const [devShare, setDevShare] = useState<{ bps: number; total: bigint } | null>(null);

  const [shieldState, setShieldState] = useState<TxButtonState>("idle");
  const [busyNote, setBusyNote] = useState<string | null>(null);
  const [closing, setClosing] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);

  const txErrors = useMemo(
    () => ({
      userRejected: t("errors.userRejected"),
      walletDisconnected: t("errors.walletDisconnected"),
      insufficientFunds: t("errors.insufficientFunds"),
      simulationFailed: t("errors.simulationFailed"),
      reverted: t("errors.txReverted"),
      unknown: t("errors.txFailed"),
    }),
    [t],
  );

  const master = useMemo<Hex | null>(() => {
    const v = ghostKey.trim();
    return /^0x[0-9a-fA-F]{64}$/.test(v) ? (v as Hex) : null;
  }, [ghostKey]);

  const epoch = status ? status[0] : 0n;
  const claimableEpoch = status ? status[5] : 0n;
  const share = status ? status[6] : 0n;
  const nextCloseMs = status ? Number(status[1]) * 1000 : undefined;
  const closeDue = status ? Date.now() >= Number(status[1]) * 1000 : false;
  // What one note would get if the round closed now. Unclaimed shares from the last round roll in at close, so this is a floor.
  const nextPerNote = status && status[2] > 0n ? status[4] / status[2] : null;

  const load = useCallback(async () => {
    const [st, size, count, received, paid] = await Promise.all([
      sdk.readContract<StatusTuple>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "vaultStatus" }),
      sdk.readContract<bigint>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "noteSize" }),
      sdk.readContract<bigint>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "noteCount" }),
      sdk.readContract<bigint>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "totalReceived" }),
      sdk.readContract<bigint>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "totalClaimed" }),
    ]);
    setStatus(st);
    setNoteSize(size);
    setTotalIn(received);
    setTotalOut(paid);
    // Vaults made before the dev share existed have no such reads: treat them as no share.
    try {
      const [bps, devTotal] = await Promise.all([
        sdk.readContract<number>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "devShareBps" }),
        sdk.readContract<bigint>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "totalDevShare" }),
      ]);
      setDevShare(Number(bps) > 0 ? { bps: Number(bps), total: devTotal } : null);
    } catch {
      setDevShare(null);
    }

    const rows: NoteRow[] = [];
    for (let offset = 0n; offset < count; offset += PAGE) {
      const page = await sdk.readContract<NotesTuple>({
        contract: "vault",
        address: context.vaultAddress,
        abi: ghostVaultAbi,
        functionName: "getNotes",
        args: [offset, PAGE],
      });
      page[0].forEach((owner, i) => {
        rows.push({ id: offset + BigInt(i), owner, activeFrom: page[1][i], exitEpoch: page[2][i], px: page[3][i], py: page[4][i] });
      });
    }
    setNotes(rows);

    if (st[5] > 0n) {
      const ep = await sdk.readContract<EpochTuple>({
        contract: "vault",
        address: context.vaultAddress,
        abi: ghostVaultAbi,
        functionName: "getEpoch",
        args: [st[5]],
      });
      setClaimH({ x: ep[6], y: ep[7] });
    } else {
      setClaimH(null);
    }

    if (context.userAddress) {
      const [ids, bal, allow] = await Promise.all([
        sdk.readContract<readonly bigint[]>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "notesOf", args: [context.userAddress] }),
        sdk.readContract<bigint>({ contract: "token", address: context.tokenAddress, abi: erc20Abi, functionName: "balanceOf", args: [context.userAddress] }),
        sdk.readContract<bigint>({ contract: "token", address: context.tokenAddress, abi: erc20Abi, functionName: "allowance", args: [context.userAddress, vault] }),
      ]);
      setMyIds([...ids]);
      setBalance(bal);
      setAllowance(allow);
    } else {
      setMyIds([]);
      setBalance(0n);
      setAllowance(0n);
    }
  }, [context.tokenAddress, context.userAddress, sdk, vault]);

  useEffect(() => {
    void load().catch((e) => setError(handleTxError(e, txErrors)));
    const timer = setInterval(() => void load().catch(() => undefined), 20_000);
    return () => clearInterval(timer);
  }, [load, txErrors]);

  useEffect(() => {
    void fetch("https://ghostbond.vercel.app/api/info", { method: "GET", credentials: "omit", redirect: "error", referrerPolicy: "no-referrer" })
      .then((r) => (r.ok ? r.json() : null))
      .then((j: { fee?: string } | null) => setRelayerFee(j && j.fee ? BigInt(j.fee) : null))
      .catch(() => setRelayerFee(null));
  }, []);

  // If Flap's Trigger callback for this round failed, the request is marked FAILED and anyone may retry it.
  const loadTrigger = useCallback(async () => {
    try {
      const pending = await sdk.readContract<boolean>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "hasPendingTrigger" });
      if (!pending) {
        setFailedTriggerId(null);
        setTriggerBooked(false);
        return;
      }
      const id = await sdk.readContract<bigint>({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "pendingTriggerId" });
      const req = await sdk.readContract<{ status: number }>({
        contract: "trigger",
        address: "0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2",
        abi: triggerServiceAbi,
        functionName: "getRequest",
        args: [id],
      });
      const failed = Number(req.status) === 2;
      setFailedTriggerId(failed ? id : null);
      setTriggerBooked(!failed);
    } catch {
      setFailedTriggerId(null);
      setTriggerBooked(false);
    }
  }, [context.vaultAddress, sdk]);

  useEffect(() => {
    void loadTrigger();
  }, [loadTrigger, status]);

  async function retryClose() {
    if (failedTriggerId === null) return;
    setError(null);
    setRetrying(true);
    try {
      const sim = await sdk.simulateContract({
        contract: "trigger",
        address: "0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2",
        abi: triggerServiceAbi,
        functionName: "retryTrigger",
        args: [failedTriggerId],
      });
      const hash = await sdk.writeContract(sim.request);
      await sdk.waitForTx(hash);
      sdk.notify.success(t("messages.epochClosed"));
      await load();
    } catch (e) {
      setError(handleTxError(e, txErrors));
    } finally {
      setRetrying(false);
    }
  }

  const loadAutoQueue = useCallback(async () => {
    try {
      const res = await fetch("https://ghostbond.vercel.app/api/auto", {
        method: "POST",
        credentials: "omit",
        redirect: "error",
        referrerPolicy: "no-referrer",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ action: "status", vault }),
      });
      const out = (await res.json()) as { queued?: { epoch: string; kx: string }[] };
      setAutoQueue(res.ok && Array.isArray(out.queued) ? out.queued : null);
    } catch {
      setAutoQueue(null);
    }
  }, [vault]);

  useEffect(() => {
    void loadAutoQueue();
  }, [loadAutoQueue]);

  // Which of my notes this ghost key controls, and whether each already claimed this epoch.
  const myNotes = useMemo<MyNote[]>(() => {
    return myIds.map((id, index) => {
      const row = notes.find((n) => n.id === id);
      let keyMatches = false;
      if (row && master) {
        const P = ptMul(GEN, noteSecret(master, vault, BigInt(index)));
        keyMatches = P.x === row.px && P.y === row.py;
      }
      return {
        id,
        owner: row?.owner ?? (context.userAddress as Address),
        activeFrom: row?.activeFrom ?? 0n,
        exitEpoch: row?.exitEpoch ?? NOT_EXITED,
        px: row?.px ?? 0n,
        py: row?.py ?? 0n,
        index,
        keyMatches,
        claimed: false,
      };
    });
  }, [context.userAddress, master, myIds, notes, vault]);

  // Look up whether each matching note's key image for the claim epoch is already spent.
  useEffect(() => {
    if (!master || !claimH || claimableEpoch === 0n) return;
    const wanted = myNotes.filter((n) => n.keyMatches);
    void Promise.all(
      wanted.map(async (n) => {
        const I = ptMul(claimH, noteSecret(master, vault, BigInt(n.index)));
        const used = await sdk.readContract<boolean>({
          contract: "vault",
          address: context.vaultAddress,
          abi: ghostVaultAbi,
          functionName: "isKeyImageUsed",
          args: [I.x, I.y],
        });
        return [`${claimableEpoch}-${n.id}`, used] as const;
      }),
    )
      .then((pairs) => setUsedImages((prev) => ({ ...prev, ...Object.fromEntries(pairs) })))
      .catch(() => undefined);
  }, [claimH, claimableEpoch, master, myNotes, sdk, vault]);

  const eligibleForClaim = useMemo(
    () => notes.filter((n) => claimableEpoch > 0n && n.activeFrom <= claimableEpoch && n.exitEpoch > claimableEpoch),
    [claimableEpoch, notes],
  );

  // Borrowed from staking dashboards: one number for "what's mine to take now".
  const claimableMine = myNotes.filter(
    (n) => n.keyMatches && claimableEpoch > 0n && n.activeFrom <= claimableEpoch && n.exitEpoch > claimableEpoch && usedImages[`${claimableEpoch}-${n.id}`] !== true,
  ).length;
  // Borrowed from mixers' "anonymity set": how many notes a claim hides among right now.
  const hideAmong = Math.min(RING_TARGET, eligibleForClaim.length);
  const privacyTone = hideAmong >= 12 ? "success" : hideAmong >= 6 ? "warning" : "danger";
  const privacyLabel = hideAmong >= 12 ? t("states.privacyStrong") : hideAmong >= 6 ? t("states.privacyFair") : t("states.privacyWeak");

  const noteCount = Math.max(0, Math.min(20, Number.parseInt(noteCountInput || "0", 10) || 0));
  const shieldAmount = noteSize * BigInt(noteCount);
  const needsApproval = shieldAmount > 0n && allowance < shieldAmount;
  const walletReady = Boolean(context.userAddress) && !sdk.wallet.isWrongNetwork;
  const recipientOk = isAddress(recipient.trim());
  const fee = useRelayer ? relayerFee ?? 0n : 0n;
  const relayerReady = !useRelayer || (relayerFee !== null && relayerFee < share);

  async function shield() {
    setError(null);
    setInfo(null);
    if (!master) {
      setError(t("errors.ghostKeyRequired"));
      return;
    }
    if (noteCount <= 0) {
      setError(t("errors.noteCountRequired"));
      return;
    }
    if (balance < shieldAmount) {
      setError(t("errors.insufficientBalance"));
      return;
    }
    try {
      if (needsApproval) {
        setShieldState("approving");
        const approveHash = await sdk.writeContract({
          contract: "token",
          address: context.tokenAddress,
          abi: erc20Abi,
          functionName: "approve",
          args: [vault, shieldAmount],
        });
        setShieldState("approval_confirming");
        await sdk.waitForTx(approveHash);
      }
      const start = myIds.length;
      const keys: bigint[] = [];
      for (let i = 0; i < noteCount; i++) {
        const P = ptMul(GEN, noteSecret(master, vault, BigInt(start + i)));
        keys.push(P.x, P.y);
      }
      setShieldState("simulating");
      const sim = await sdk.simulateContract({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "shield", args: [keys] });
      setShieldState("writing");
      const hash = await sdk.writeContract(sim.request);
      setShieldState("confirming");
      await sdk.waitForTx(hash);
      setShieldState("success");
      sdk.notify.success(t("messages.shielded"));
      await load();
    } catch (e) {
      setError(handleTxError(e, txErrors));
      setShieldState("failed");
    }
  }

  async function unshield(note: MyNote) {
    setError(null);
    setBusyNote(`u-${note.id}`);
    try {
      const sim = await sdk.simulateContract({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "unshield", args: [note.id] });
      const hash = await sdk.writeContract(sim.request);
      await sdk.waitForTx(hash);
      sdk.notify.success(t("messages.unshielded"));
      await load();
    } catch (e) {
      setError(handleTxError(e, txErrors));
    } finally {
      setBusyNote(null);
    }
  }

  async function closeEpoch() {
    setError(null);
    setClosing(true);
    try {
      const sim = await sdk.simulateContract({ contract: "vault", address: context.vaultAddress, abi: ghostVaultAbi, functionName: "closeEpoch" });
      const hash = await sdk.writeContract(sim.request);
      await sdk.waitForTx(hash);
      sdk.notify.success(t("messages.epochClosed"));
      await load();
    } catch (e) {
      setError(handleTxError(e, txErrors));
    } finally {
      setClosing(false);
    }
  }

  function buildClaim(note: MyNote) {
    if (!master || !claimH) throw new Error(t("errors.ghostKeyRequired"));
    const others = eligibleForClaim.filter((n) => n.id !== note.id);
    const decoys: NoteRow[] = [];
    if (others.length <= RING_TARGET - 1) {
      decoys.push(...others);
    } else {
      const pool = [...others];
      while (decoys.length < RING_TARGET - 1) {
        decoys.push(pool.splice(randomIndex(pool.length), 1)[0]);
      }
    }
    const mine = eligibleForClaim.find((n) => n.id === note.id);
    if (!mine) throw new Error(t("errors.noteNotEligible"));
    const ringRows = [...decoys, mine].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
    const ring = ringRows.map((r) => r.id);
    const pubs = ringRows.map((r) => ({ x: r.px, y: r.py }));
    const pos = ringRows.findIndex((r) => r.id === note.id);
    const to = recipient.trim() as Address;
    const m = claimMessage(BigInt(context.chainId), vault, claimableEpoch, ring, to, fee);
    const sig = signRing(m, pubs, pos, noteSecret(master, vault, BigInt(note.index)), claimH);
    return { epoch: claimableEpoch, ring, keyImage: [sig.keyImage.x, sig.keyImage.y] as const, c0: sig.c0, s: sig.s, recipient: to, fee };
  }

  async function claim(note: MyNote) {
    setError(null);
    setInfo(null);
    setTicket(null);
    if (!recipientOk) {
      setError(t("errors.recipientRequired"));
      return;
    }
    setBusyNote(`c-${note.id}`);
    try {
      const c = buildClaim(note);
      if (useRelayer) {
        const body = JSON.stringify({
          chainId: String(context.chainId),
          vault,
          epoch: c.epoch.toString(),
          ring: c.ring.map(String),
          keyImage: c.keyImage.map(String),
          c0: c.c0.toString(),
          s: c.s.map(String),
          recipient: c.recipient,
          fee: c.fee.toString(),
        });
        const res = await fetch("https://ghostbond.vercel.app/api/relay", {
          method: "POST",
          credentials: "omit",
          redirect: "error",
          referrerPolicy: "no-referrer",
          headers: { "content-type": "application/json" },
          body,
        });
        const out = (await res.json()) as { hash?: string; error?: string };
        if (!res.ok || !out.hash) throw new Error(out.error || t("errors.relayFailed"));
        setInfo(t("messages.relayed", undefined, { hash: out.hash }));
      } else {
        const sim = await sdk.simulateContract({
          contract: "vault",
          address: context.vaultAddress,
          abi: ghostVaultAbi,
          functionName: "claim",
          args: [c.epoch, c.ring, c.keyImage, c.c0, c.s, c.recipient, c.fee],
        });
        const hash = await sdk.writeContract(sim.request);
        await sdk.waitForTx(hash);
        sdk.notify.success(t("messages.claimed"));
      }
      setUsedImages((prev) => ({ ...prev, [`${claimableEpoch}-${note.id}`]: true }));
      await load();
    } catch (e) {
      setError(e instanceof Error && !("shortMessage" in e) ? e.message : handleTxError(e, txErrors));
    } finally {
      setBusyNote(null);
    }
  }

  // Rounds of my notes that the relayer already holds a signed claim for.
  const myQueued = useMemo(() => {
    if (!master || !autoQueue || autoQueue.length === 0) return [] as { id: bigint; epoch: bigint }[];
    const found: { id: bigint; epoch: bigint }[] = [];
    const byEpoch = new Map<string, Set<string>>();
    for (const q of autoQueue) {
      if (!byEpoch.has(q.epoch)) byEpoch.set(q.epoch, new Set());
      byEpoch.get(q.epoch)!.add(q.kx);
    }
    for (const [e, set] of byEpoch) {
      const H = epochBase(BigInt(context.chainId), vault, BigInt(e));
      for (const n of myNotes) {
        if (!n.keyMatches) continue;
        if (set.has(String(ptMul(H, noteSecret(master, vault, BigInt(n.index))).x))) found.push({ id: n.id, epoch: BigInt(e) });
      }
    }
    return found.sort((a, b) => (a.epoch < b.epoch ? -1 : a.epoch > b.epoch ? 1 : 0));
  }, [autoQueue, context.chainId, master, myNotes, vault]);

  const autoCount = Math.max(1, Math.min(12, Number.parseInt(autoRounds || "0", 10) || 1));

  async function queueAuto() {
    setError(null);
    setInfo(null);
    if (!master) {
      setError(t("errors.ghostKeyRequired"));
      return;
    }
    if (!recipientOk) {
      setError(t("errors.recipientRequired"));
      return;
    }
    if (relayerFee === null) {
      setError(t("states.relayerOffline"));
      return;
    }
    const mine = myNotes.filter((n) => n.keyMatches && n.exitEpoch === NOT_EXITED);
    if (mine.length === 0) {
      setError(t("errors.noteNotEligible"));
      return;
    }
    setAutoBusy(true);
    try {
      const to = recipient.trim() as Address;
      const live = notes.filter((n) => n.exitEpoch === NOT_EXITED);
      const claims: Record<string, unknown>[] = [];
      for (const note of mine) {
        // Sign from the first round this note earns in; every ring note must earn in all signed rounds.
        const start = note.activeFrom > epoch ? note.activeFrom : epoch;
        const others = live.filter((n) => n.id !== note.id && n.activeFrom <= start);
        const decoys: NoteRow[] = [];
        const pool = [...others];
        while (decoys.length < RING_TARGET - 1 && pool.length > 0) decoys.push(pool.splice(randomIndex(pool.length), 1)[0]);
        const me = live.find((n) => n.id === note.id)!;
        const ringRows = [...decoys, me].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
        const ring = ringRows.map((r) => r.id);
        const pubs = ringRows.map((r) => ({ x: r.px, y: r.py }));
        const pos = ringRows.findIndex((r) => r.id === note.id);
        const x = noteSecret(master, vault, BigInt(note.index));
        for (let k = 0n; k < BigInt(autoCount); k++) {
          const e = start + k;
          setAutoProgress(t("states.autoSigning", undefined, { done: String(claims.length + 1), total: String(mine.length * autoCount) }));
          await new Promise((r) => setTimeout(r, 0)); // let the progress line paint between signatures
          const m = claimMessage(BigInt(context.chainId), vault, e, ring, to, relayerFee);
          const sig = signRing(m, pubs, pos, x, epochBase(BigInt(context.chainId), vault, e));
          claims.push({
            epoch: e.toString(),
            ring: ring.map(String),
            keyImage: [sig.keyImage.x.toString(), sig.keyImage.y.toString()],
            c0: sig.c0.toString(),
            s: sig.s.map(String),
            recipient: to,
            fee: relayerFee.toString(),
          });
        }
      }
      for (let i = 0; i < claims.length; i += 24) {
        const res = await fetch("https://ghostbond.vercel.app/api/auto", {
          method: "POST",
          credentials: "omit",
          redirect: "error",
          referrerPolicy: "no-referrer",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ action: "queue", chainId: String(context.chainId), vault, claims: claims.slice(i, i + 24) }),
        });
        const out = (await res.json()) as { queued?: number; error?: string };
        if (!res.ok) throw new Error(out.error || t("errors.relayFailed"));
      }
      setInfo(t("messages.autoQueued", undefined, { count: String(claims.length) }));
      await loadAutoQueue();
    } catch (e) {
      setError(e instanceof Error ? e.message : t("errors.relayFailed"));
    } finally {
      setAutoBusy(false);
      setAutoProgress(null);
    }
  }

  function makeTicket(note: MyNote) {
    setError(null);
    if (!recipientOk) {
      setError(t("errors.recipientRequired"));
      return;
    }
    try {
      const c = buildClaim(note);
      setTicket(
        JSON.stringify({
          vault,
          fn: "claim(uint256,uint256[],uint256[2],uint256,uint256[],address,uint256)",
          args: [c.epoch.toString(), c.ring.map(String), c.keyImage.map(String), c.c0.toString(), c.s.map(String), c.recipient, c.fee.toString()],
        }),
      );
    } catch (e) {
      setError(e instanceof Error ? e.message : t("errors.txFailed"));
    }
  }

  const riskLevel = host.vaultInfo?.riskLevel ?? host.taxInfo?.vaultInfo?.riskLevel ?? null;
  const riskLabel =
    riskLevel === 1
      ? t("states.riskLow")
      : riskLevel === 2
        ? t("states.riskLowMedium")
        : riskLevel === 3
          ? t("states.riskMedium")
          : riskLevel === 4
            ? t("states.riskHigh")
            : riskLevel === 0
              ? t("states.riskUnverified")
              : t("states.riskMissing");
  const riskTone = riskLevel === null || riskLevel === 0 || riskLevel >= 4 ? "danger" : riskLevel >= 3 ? "warning" : "success";
  const marketPhaseLabel =
    host.marketPhase === "internal-market"
      ? t("states.marketPhaseInternal")
      : host.marketPhase === "dex-listed"
        ? t("states.marketPhaseDexListed")
        : t("states.marketPhaseUnknown");

  const noteState = (n: MyNote) =>
    n.exitEpoch !== NOT_EXITED ? t("states.noteUnshielded") : n.activeFrom > epoch ? t("states.noteWaiting") : t("states.noteEarning");

  return (
    <div className="w-full space-y-3 bg-[linear-gradient(rgba(255,255,255,0.018)_1px,transparent_1px),linear-gradient(90deg,rgba(255,255,255,0.018)_1px,transparent_1px)] bg-[length:34px_34px] sm:space-y-4">
      <Card className="overflow-hidden rounded-[18px] border-white/10 bg-gradient-to-b from-[#0e141d] to-[#070b11] shadow-[0_20px_70px_-38px_rgba(160,120,255,0.65)]">
        <CardHeader className="p-4 pb-3 sm:p-5 sm:pb-4">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div className="min-w-0 space-y-2">
              <div className="flex items-center gap-2">
                <Ghost className="h-5 w-5 text-[#b69cff]" />
                <CardTitle className="text-base sm:text-lg">{t("title")}</CardTitle>
              </div>
              <p className="max-w-2xl text-sm font-medium leading-6 text-[#7c8899]">{t("subtitle")}</p>
            </div>
            <div className="flex flex-wrap justify-end gap-2">
              <StatusBadge tone={riskTone}>{riskLabel}</StatusBadge>
              <StatusBadge tone="neutral">{marketPhaseLabel}</StatusBadge>
            </div>
          </div>
        </CardHeader>

        <CardContent className="space-y-3 p-4 pt-0 sm:space-y-4 sm:p-5 sm:pt-0">
          <div className="rounded-[14px] border border-white/10 bg-black/25 p-3 sm:rounded-[16px] sm:p-4">
            <div className="text-sm font-semibold text-[#eaf1f8]">{t("sections.mechanism")}</div>
            <div className="mt-3 flex items-stretch gap-1.5 sm:gap-2">
              <FlowNode title={t("flow.shield")} detail={t("flow.shieldDetail")} />
              <FlowArrow />
              <FlowNode title={t("flow.earn")} detail={t("flow.earnDetail")} />
              <FlowArrow />
              <FlowNode title={t("flow.ghost")} detail={t("flow.ghostDetail")} />
            </div>
            <p className="mt-3 text-xs font-semibold leading-5 text-[#7c8899] sm:text-sm sm:leading-6">{t("flow.description")}</p>
          </div>

          {riskLevel === null ? <Alert tone="danger">{t("notices.riskMissing")}</Alert> : null}

          {/* Public vault: anyone can see the money. Only who claims stays private. */}
          <div className="rounded-[14px] border border-white/10 bg-black/25 p-3 sm:rounded-[16px] sm:p-4">
            <div className="flex items-center gap-2 text-sm font-semibold text-[#eaf1f8]">
              <Eye className="h-4 w-4 text-[#2fd39b]" />
              {t("sections.publicVault")}
            </div>
            <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.publicVault")}</p>

            <div className="mt-3 grid grid-cols-2 gap-2 lg:grid-cols-4">
              <Metric label={t("labels.pool")} value={formatTokenAmount(status?.[4], 18, 6)} hint={t("labels.roundNumber", undefined, { epoch: epoch ? String(epoch) : "-" })} tone="success" />
              <Metric label={t("labels.nextPerNote")} value={nextPerNote === null ? "-" : formatTokenAmount(nextPerNote, 18, 6)} hint={t("labels.nextPerNoteHint")} tone="primary" />
              <Metric label={t("labels.earningNotes")} value={status ? String(status[2]) : "-"} hint={t("labels.waitingNotes", undefined, { count: status ? String(status[3]) : "0" })} />
              <Metric label={t("labels.sharePerNote")} value={formatTokenAmount(share, 18, 6)} hint={t("labels.forEpoch", undefined, { epoch: String(claimableEpoch) })} tone="success" />
            </div>

            <div className="mt-2 grid gap-2 sm:grid-cols-2">
              <DetailTile icon={<Timer className="h-4 w-4" />} label={t("labels.nextClose")} value={<Countdown targetTimeMs={nextCloseMs} />} detail={triggerBooked ? t("hints.triggerBooked") : t("hints.nextClose")} tone="muted" />
              <div className="rounded-[12px] border border-white/10 bg-white/[0.03] p-3">
                <div className="text-xs font-medium text-[#7c8899]">{t("labels.closeEpoch")}</div>
                <Button className="mt-2 w-full" variant="outline" loading={closing} disabled={!walletReady || !closeDue} onClick={() => void closeEpoch()}>
                  {closeDue ? t("actions.closeEpoch") : t("states.notDue")}
                </Button>
                <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.closeAnyone")}</p>
                {failedTriggerId !== null ? (
                  <Button className="mt-2 w-full" variant="secondary" loading={retrying} disabled={!walletReady} onClick={() => void retryClose()}>
                    {t("actions.retryClose")}
                  </Button>
                ) : null}
                {failedTriggerId !== null ? <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.retryClose")}</p> : null}
              </div>
            </div>

            <dl className="mt-3 grid grid-cols-2 gap-x-3 gap-y-1.5 border-t border-white/10 pt-3 text-xs sm:grid-cols-4">
              <PublicFact label={t("labels.totalIn")} value={totalIn === null ? "-" : `${formatTokenAmount(totalIn, 18, 6)} BNB`} />
              <PublicFact label={t("labels.totalOut")} value={totalOut === null ? "-" : `${formatTokenAmount(totalOut, 18, 6)} BNB`} />
              <PublicFact label={t("labels.claimsMade")} value={status ? String(status[7]) : "-"} />
              <PublicFact label={t("labels.roundsClosed")} value={epoch > 0n ? String(epoch - 1n) : "-"} />
            </dl>
            {devShare ? (
              <p className="mt-2 text-xs font-medium leading-5 text-[#7c8899]">
                {t("hints.devShare", undefined, { pct: String(devShare.bps / 100), amount: formatTokenAmount(devShare.total, 18, 6) })}
              </p>
            ) : null}
          </div>

          {/* Ghost key */}
          <div className="rounded-[14px] border border-[#b69cff]/30 bg-[#b69cff]/[0.06] p-3 sm:p-4">
            <div className="flex items-center gap-2 text-sm font-semibold text-[#eaf1f8]">
              <KeyRound className="h-4 w-4 text-[#b69cff]" />
              {t("sections.ghostKey")}
            </div>
            <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.ghostKey")}</p>
            <div className="mt-3 grid gap-2 sm:grid-cols-[1fr_auto]">
              <Input type="password" autoComplete="off" spellCheck={false} placeholder={t("labels.ghostKeyPlaceholder")} value={ghostKey} onChange={(e) => setGhostKey(e.target.value)} />
              <Button
                variant="secondary"
                onClick={() => {
                  const k = freshGhostKey();
                  setNewKeyShown(k);
                  setGhostKey(k);
                }}
              >
                {t("actions.newGhostKey")}
              </Button>
            </div>
            {newKeyShown ? (
              <div className="mt-3 space-y-2">
                <Alert tone="warning">{t("notices.saveGhostKey")}</Alert>
                <div className="flex flex-wrap items-center gap-2 break-all rounded-[10px] border border-white/10 bg-black/40 p-2 font-mono text-xs text-[#eaf1f8]">
                  <span className="min-w-0 flex-1">{newKeyShown}</span>
                  <CopyButton value={newKeyShown} label={t("actions.copyKey")} />
                </div>
              </div>
            ) : null}
            {ghostKey && !master ? <Alert tone="danger">{t("errors.ghostKeyFormat")}</Alert> : null}
          </div>

          {/* Shield */}
          <div className="rounded-[14px] border border-white/10 bg-black/30 p-3 sm:p-4">
            <div className="flex items-center gap-2 text-sm font-semibold text-[#eaf1f8]">
              <ShieldCheck className="h-4 w-4 text-[#4c8dff]" />
              {t("sections.shield")}
            </div>
            <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">
              {t("hints.shield", undefined, { size: formatTokenAmount(noteSize, 18, 2), symbol: context.tokenSymbol ?? "" })}
            </p>
            <div className="mt-3 grid gap-2 sm:grid-cols-3">
              <label className="block space-y-1">
                <span className="text-xs font-semibold text-[#d8e2ef]">{t("labels.noteCount")}</span>
                <Input value={noteCountInput} inputMode="numeric" onChange={(e) => setNoteCountInput(e.target.value)} />
              </label>
              <DetailTile icon={<Wallet className="h-4 w-4" />} label={t("labels.shieldAmount")} value={formatTokenAmount(shieldAmount, 18, 2)} detail={context.tokenSymbol} tone="primary" />
              <DetailTile label={t("labels.balance")} value={formatTokenAmount(balance, 18, 2)} detail={context.tokenSymbol} tone="muted" />
            </div>
            <TxButton
              className="mt-3 w-full"
              idleLabel={needsApproval ? t("actions.approveAndShield") : t("actions.shield")}
              state={shieldState}
              onClick={() => void shield()}
              disabled={!walletReady || !master || noteCount <= 0}
            />
          </div>

          {/* My notes + ghost claim */}
          <div className="rounded-[14px] border border-white/10 bg-black/30 p-3 sm:p-4">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div className="flex items-center gap-2 text-sm font-semibold text-[#eaf1f8]">
                <EyeOff className="h-4 w-4 text-[#b69cff]" />
                {t("sections.claim")}
              </div>
              <Button variant="secondary" size="sm" onClick={() => void load()}>
                <RefreshCcw className="h-4 w-4" />
                {t("actions.refresh")}
              </Button>
            </div>
            <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.claim", undefined, { epoch: String(claimableEpoch) })}</p>
            <div className="mt-2 flex flex-wrap gap-2">
              <StatusBadge tone={claimableMine > 0 ? "success" : "neutral"}>
                {t("states.yoursNow", undefined, { amount: formatTokenAmount(share * BigInt(claimableMine), 18, 6), count: String(claimableMine) })}
              </StatusBadge>
              <StatusBadge tone={privacyTone}>{t("states.hideAmong", undefined, { count: String(hideAmong), level: privacyLabel })}</StatusBadge>
            </div>

            <div className="mt-3 grid gap-2 sm:grid-cols-[1fr_auto]">
              <Input placeholder={t("labels.recipientPlaceholder")} value={recipient} onChange={(e) => setRecipient(e.target.value)} spellCheck={false} />
              <div className="flex gap-2">
                <Button variant={useRelayer ? "default" : "outline"} size="sm" onClick={() => setUseRelayer(true)}>
                  <Send className="h-4 w-4" />
                  {t("actions.viaRelayer")}
                </Button>
                <Button variant={useRelayer ? "outline" : "default"} size="sm" onClick={() => setUseRelayer(false)}>
                  {t("actions.selfSubmit")}
                </Button>
              </div>
            </div>
            <p className="mt-2 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.payoutWallet")}</p>
            {useRelayer ? (
              <p className="mt-2 text-xs font-medium text-[#7c8899]">
                {relayerFee === null ? t("states.relayerOffline") : t("hints.relayerFee", undefined, { fee: formatTokenAmount(relayerFee, 18, 6) })}
              </p>
            ) : (
              <Alert tone="warning">{t("notices.selfSubmitLinks")}</Alert>
            )}

            <div className="mt-3 space-y-2">
              {!context.userAddress ? <Alert tone="info">{t("states.connectWallet")}</Alert> : null}
              {context.userAddress && myNotes.length === 0 ? <Alert tone="info">{t("states.noNotes")}</Alert> : null}
              {myNotes.map((n) => {
                const eligible = claimableEpoch > 0n && n.activeFrom <= claimableEpoch && n.exitEpoch > claimableEpoch;
                const claimed = usedImages[`${claimableEpoch}-${n.id}`] === true;
                return (
                  <div key={String(n.id)} className="flex flex-wrap items-center justify-between gap-2 rounded-[12px] border border-white/10 bg-white/[0.03] p-3">
                    <div className="min-w-0">
                      <div className="font-mono text-sm font-semibold text-[#eaf1f8]">{t("labels.noteId", undefined, { id: String(n.id) })}</div>
                      <div className="text-xs font-medium text-[#7c8899]">
                        {noteState(n)} · {master ? (n.keyMatches ? t("states.keyMatches") : t("states.keyMismatch")) : t("states.keyMissing")}
                      </div>
                    </div>
                    <div className="flex flex-wrap gap-2">
                      <Button
                        size="sm"
                        loading={busyNote === `c-${n.id}`}
                        disabled={!eligible || claimed || !n.keyMatches || !recipientOk || !relayerReady || (!useRelayer && !walletReady) || share === 0n}
                        onClick={() => void claim(n)}
                      >
                        <Ghost className="h-4 w-4" />
                        {claimed ? t("states.claimed") : t("actions.ghostClaim")}
                      </Button>
                      <Button size="sm" variant="ghost" disabled={!eligible || claimed || !n.keyMatches || !recipientOk || share === 0n} onClick={() => makeTicket(n)}>
                        {t("actions.ticket")}
                      </Button>
                      <Button
                        size="sm"
                        variant="outline"
                        loading={busyNote === `u-${n.id}`}
                        disabled={!walletReady || n.exitEpoch !== NOT_EXITED}
                        onClick={() => void unshield(n)}
                      >
                        {t("actions.unshield")}
                      </Button>
                    </div>
                  </div>
                );
              })}
            </div>

            <div className="mt-4 rounded-[14px] border border-white/10 bg-white/[0.02] p-3">
              <div className="flex items-center gap-2 text-sm font-bold text-[#eaf1f8]">
                <Timer className="h-4 w-4 text-[#b69cff]" />
                {t("sections.auto")}
              </div>
              <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("hints.auto")}</p>
              <div className="mt-2 grid gap-2 sm:grid-cols-[120px_1fr]">
                <Input
                  inputMode="numeric"
                  aria-label={t("labels.autoRounds")}
                  value={autoRounds}
                  onChange={(e) => setAutoRounds(e.target.value.replace(/[^0-9]/g, "").slice(0, 2))}
                />
                <Button
                  size="sm"
                  loading={autoBusy}
                  disabled={!master || !recipientOk || relayerFee === null || !myNotes.some((n) => n.keyMatches && n.exitEpoch === NOT_EXITED)}
                  onClick={() => void queueAuto()}
                >
                  <Send className="h-4 w-4" />
                  {t("actions.queueAuto", undefined, { count: String(autoCount) })}
                </Button>
              </div>
              <p className="mt-2 text-xs font-medium text-[#7c8899]">
                {autoProgress
                  ? autoProgress
                  : myQueued.length > 0
                  ? t("states.autoQueued", undefined, {
                      count: String(myQueued.length),
                      first: String(myQueued[0].epoch),
                      last: String(myQueued[myQueued.length - 1].epoch),
                    })
                  : t("states.autoNone")}
              </p>
              <p className="mt-1 text-xs font-medium leading-5 text-[#7c8899]">{t("notices.autoLinks")}</p>
            </div>

            <Alert tone="info">{t("notices.fallback")}</Alert>

            {ticket ? (
              <div className="mt-3 space-y-2">
                <Alert tone="info">{t("notices.ticket")}</Alert>
                <div className="flex items-start gap-2 break-all rounded-[10px] border border-white/10 bg-black/40 p-2 font-mono text-[11px] text-[#c8d3e0]">
                  <span className="min-w-0 flex-1">{ticket}</span>
                  <CopyButton value={ticket} label={t("actions.copyTicket")} />
                </div>
              </div>
            ) : null}
          </div>

          {error ? <Alert tone="danger">{error}</Alert> : null}
          {info ? <Alert tone="success">{info}</Alert> : null}
          {sdk.wallet.isWrongNetwork ? (
            <Button className="w-full" variant="outline" loading={sdk.wallet.isSwitchingChain} onClick={() => void sdk.wallet.switchChain().catch((e) => setError(handleTxError(e, txErrors)))}>
              {t("actions.switchNetwork")}
            </Button>
          ) : null}

          <div className="grid gap-2 sm:grid-cols-3">
            <DetailTile label={t("labels.vault")} value={<AddressLink address={vault} explorerBaseUrl={context.explorerBaseUrl} />} tone="muted" />
            <DetailTile label={t("labels.token")} value={<AddressLink address={context.tokenAddress} explorerBaseUrl={context.explorerBaseUrl} label={context.tokenSymbol} />} tone="muted" />
            <DetailTile label={t("labels.ringSize")} value={String(Math.min(RING_TARGET, eligibleForClaim.length))} detail={t("hints.ringSize")} tone="muted" />
          </div>

          <Alert>{t("notices.privacy")}</Alert>
        </CardContent>
      </Card>
    </div>
  );
}

function PublicFact({ label, value }: { label: string; value: string }) {
  return (
    <div className="min-w-0">
      <dt className="font-medium text-[#7c8899]">{label}</dt>
      <dd className="truncate font-semibold tabular-nums text-[#d8e2ef]">{value}</dd>
    </div>
  );
}

function FlowNode({ title, detail }: { title: string; detail: string }) {
  return (
    <div className="min-w-0 flex-1 rounded-[10px] border border-white/10 bg-white/[0.03] px-2 py-2 text-center sm:rounded-[11px] sm:py-3">
      <div className="truncate text-xs font-semibold text-[#eaf1f8] sm:text-sm">{title}</div>
      <div className="mt-0.5 truncate text-[10px] font-medium text-[#5a6678] sm:mt-1">{detail}</div>
    </div>
  );
}

function FlowArrow() {
  return (
    <div className="grid place-items-center font-mono text-sm font-semibold text-[#b69cff]" aria-hidden="true">
      <ArrowRight className="h-4 w-4" />
    </div>
  );
}
