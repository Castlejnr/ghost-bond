import { parseAbi } from "viem";

export const ghostVaultAbi = parseAbi([
  "function vaultStatus() view returns (uint256 epoch, uint256 nextCloseAt, uint256 earningNotes, uint256 waitingNotes, uint256 poolThisEpoch, uint256 claimableEpoch, uint256 sharePerNote, uint256 claimsMade)",
  "function noteSize() view returns (uint256)",
  "function noteCount() view returns (uint256)",
  "function notesOf(address owner) view returns (uint256[])",
  "function getNotes(uint256 offset, uint256 limit) view returns (address[] owners, uint256[] activeFrom, uint256[] exitEpoch, uint256[] px, uint256[] py)",
  "function getEpoch(uint256 epoch) view returns (uint256 revenue, uint256 perNote, uint256 eligibleNotes, uint256 claims, uint256 claimed, uint256 closedAt, uint256 hx, uint256 hy)",
  "function isKeyImageUsed(uint256 ix, uint256 iy) view returns (bool)",
  "function totalReceived() view returns (uint256)",
  "function totalClaimed() view returns (uint256)",
  "function devShareBps() view returns (uint16)",
  "function totalDevShare() view returns (uint256)",
  "function shield(uint256[] pubkeys)",
  "function unshield(uint256 noteId)",
  "function closeEpoch()",
  "function triggerService() view returns (address)",
  "function hasPendingTrigger() view returns (bool)",
  "function pendingTriggerId() view returns (uint256)",
  "function claim(uint256 epoch, uint256[] ring, uint256[2] keyImage, uint256 c0, uint256[] s, address recipient, uint256 fee)",
]);

// Flap Trigger Service: closes rounds on time. A callback that fails is marked FAILED, and anyone may retry it.
export const triggerServiceAbi = parseAbi([
  "function getRequest(uint256 requestId) view returns ((address requester, uint64 executeAfter, uint8 status, uint128 feePaid))",
  "function retryTrigger(uint256 requestId)",
]);
