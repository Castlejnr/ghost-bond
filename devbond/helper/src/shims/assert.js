// Browser stand-in for node's assert, which Reclaim's SDK uses when it checks a proof.
export default function assert(cond, message) {
  if (!cond) throw new Error(message || "assertion failed");
}
