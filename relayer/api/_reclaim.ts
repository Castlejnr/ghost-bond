// Bond helper: the small part of Reclaim's Builder API the relayer uses (https://build.reclaimprotocol.org/openapi.yaml).
// Env: RECLAIM_ORG_SECRET (the org's API key, rorg_…), RECLAIM_X_PROVIDER_ID and optional RECLAIM_X_PROVIDER_VERSION
// (our own private X provider in the Ghost Bond org). The server never logs a request or a result.
export const BUILDER = "https://build.reclaimprotocol.org";

export function reclaimEnv() {
  const secret = process.env.RECLAIM_ORG_SECRET;
  const providerId = process.env.RECLAIM_X_PROVIDER_ID;
  if (!secret || !/^rorg_/.test(secret) || !providerId) return null;
  return { secret, providerId, version: process.env.RECLAIM_X_PROVIDER_VERSION || "" };
}

export async function builder(secret: string, method: string, path: string, body?: unknown) {
  const res = await fetch(BUILDER + path, {
    method,
    headers: { authorization: `Bearer ${secret}`, accept: "application/json", ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data: any = null;
  try { data = text ? JSON.parse(text) : null; } catch { data = null; }
  // Reclaim's problem details only, never the request or the result, go back to the caller on an error
  if (!res.ok) throw Object.assign(new Error(data?.detail || data?.title || `Reclaim ${res.status}`), { status: res.status });
  return data;
}

export const isUuid = (s: unknown): s is string =>
  typeof s === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);

// Reclaim opens sessions, and stores their results for us, only while the org's pull subscription lease is live
// (listenerExpiresAt). Repeating the create call renews it and returns the same subscription, so the session route
// renews before opening a session and the result route renews on every poll while a dev's check is open.
export const ensurePull = (secret: string) =>
  builder(secret, "POST", "/verifications/callback-subscriptions", { deliveryMode: "pull" });
