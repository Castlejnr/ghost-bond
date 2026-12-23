import { createPublicClient, createWalletClient, http, parseAbi, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { bscTestnet } from "viem/chains";

export const claimAbi = parseAbi([
  "function claim(uint256 epoch, uint256[] ring, uint256[2] keyImage, uint256 c0, uint256[] s, address recipient, uint256 fee)",
  "function noteSize() view returns (uint256)",
]);

/** Flat fee the relayer asks for, in wei. Signed into each claim, so it can't be raised afterwards. */
export const FEE_WEI = BigInt(process.env.RELAYER_FEE_WEI ?? "100000000000000"); // 0.0001 BNB

export function clients() {
  const key = process.env.RELAYER_KEY as Hex | undefined;
  if (!key) throw new Error("relayer not configured");
  const transport = http(process.env.BSC_TESTNET_RPC ?? "https://bsc-testnet-dataseed.bnbchain.org");
  const account = privateKeyToAccount(key);
  return {
    account,
    pub: createPublicClient({ chain: bscTestnet, transport }),
    wallet: createWalletClient({ chain: bscTestnet, transport, account }),
  };
}

export function cors(res: { setHeader(k: string, v: string): void }) {
  res.setHeader("Access-Control-Allow-Origin", "*");
  res.setHeader("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "content-type");
  res.setHeader("Cache-Control", "no-store");
}
