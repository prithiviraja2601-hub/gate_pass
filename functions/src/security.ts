import { createHash, createPublicKey, verify as cryptoVerify } from "node:crypto";
import type { IncomingHttpHeaders } from "node:http";
import type {
  AuthenticationResponseJSON,
  AuthenticatorTransportFuture,
  RegistrationResponseJSON,
} from "@simplewebauthn/server/esm/deps.js";

/**
 * Computes SHA-256 base64url digest of a DER SPKI public key as the deterministic deviceId.
 */
export function computeDeviceIdFromSpki(spkiBase64: string): string {
  const der = Buffer.from(spkiBase64, "base64");
  if (der.length < 32) {
    throw new Error("Invalid public key.");
  }
  // Validate that Node can parse this as an EC SPKI key.
  createPublicKey({ key: der, format: "der", type: "spki" });
  return createHash("sha256").update(der).digest("base64url");
}

/**
 * Verifies a WebCrypto ECDSA P-256 SHA-256 signature (IEEE P1363 format).
 */
export function verifyDeviceSignature(params: {
  spkiBase64: string;
  payload: string;
  signatureBase64: string;
}): boolean {
  try {
    const publicKey = createPublicKey({
      key: Buffer.from(params.spkiBase64, "base64"),
      format: "der",
      type: "spki",
    });
    const signature = Buffer.from(params.signatureBase64, "base64");
    return cryptoVerify(
      "sha256",
      Buffer.from(params.payload, "utf8"),
      { key: publicKey, dsaEncoding: "ieee-p1363" },
      signature,
    );
  } catch {
    return false;
  }
}

/**
 * Extracts rpID and expectedOrigin from the HTTP request headers.
 */
export function resolveWebAuthnContext(
  headers: IncomingHttpHeaders,
): { rpID: string; origin: string } {
  const originHeader = typeof headers.origin === "string" ? headers.origin : "";
  if (originHeader) {
    try {
      const url = new URL(originHeader);
      return { rpID: url.hostname, origin: url.origin };
    } catch {
      // Fallback below
    }
  }
  const hostHeader = typeof headers.host === "string" ? headers.host : "localhost";
  const hostname = hostHeader.split(":")[0] || "localhost";
  const proto = hostname === "localhost" || hostname === "127.0.0.1" ? "http" : "https";
  return { rpID: hostname, origin: `${proto}://${hostHeader}` };
}

/**
 * Extracts the client IP from x-forwarded-for or socket ip.
 */
export function extractClientIp(
  headers: IncomingHttpHeaders,
  fallbackIp?: string,
): string {
  const forwarded = headers["x-forwarded-for"];
  if (typeof forwarded === "string" && forwarded.trim()) {
    return normalizeIp(forwarded.split(",")[0].trim());
  }
  if (Array.isArray(forwarded) && forwarded.length > 0) {
    return normalizeIp(forwarded[0].split(",")[0].trim());
  }
  return normalizeIp(fallbackIp ?? "");
}

function normalizeIp(ip: string): string {
  if (ip.startsWith("::ffff:")) {
    return ip.slice(7);
  }
  return ip;
}

/**
 * Haversine distance in meters between two WGS84 coordinates.
 */
export function haversineMeters(
  lat1: number,
  lon1: number,
  lat2: number,
  lon2: number,
): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const R = 6371000;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) *
      Math.cos(toRad(lat2)) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return R * c;
}

export type {
  AuthenticationResponseJSON,
  AuthenticatorTransportFuture,
  RegistrationResponseJSON,
};
