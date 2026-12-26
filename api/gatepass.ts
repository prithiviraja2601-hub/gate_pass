import { createHash, createPublicKey, randomBytes, verify as cryptoVerify } from "node:crypto";
import type { IncomingMessage, ServerResponse } from "node:http";
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
} from "@simplewebauthn/server";
import { cert, getApps, initializeApp } from "firebase-admin/app";
import { getAuth, type DecodedIdToken } from "firebase-admin/auth";
import { FieldValue, getFirestore } from "firebase-admin/firestore";

type RegistrationResponseJSON = Parameters<typeof verifyRegistrationResponse>[0]["response"];
type AuthenticationResponseJSON = Parameters<typeof verifyAuthenticationResponse>[0]["response"];
type AuthenticatorTransportFuture = NonNullable<
  Parameters<typeof verifyAuthenticationResponse>[0]["credential"]["transports"]
>[number];

const KOLKATA_TZ = "Asia/Kolkata";
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

const ALLOWED_ORIGINS = new Set([
  "https://gatepass-2652c.web.app",
  "https://gatepass-2652c.firebaseapp.com",
  "https://gatepass-2652c-warden.web.app",
  "https://gatepass-2652c-warden.firebaseapp.com",
]);

function ensureAdmin() {
  if (getApps().length > 0) return;
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON?.trim();
  if (!raw) {
    throw new ApiError(500, "failed-precondition", "FIREBASE_SERVICE_ACCOUNT_JSON is not configured on Vercel.");
  }
  let serviceAccount: Record<string, unknown>;
  try {
    const jsonText = raw.startsWith("{")
      ? raw
      : Buffer.from(raw, "base64").toString("utf8");
    serviceAccount = JSON.parse(jsonText) as Record<string, unknown>;
  } catch {
    throw new ApiError(
      500,
      "invalid-env",
      `FIREBASE_SERVICE_ACCOUNT_JSON in Vercel could not be parsed (length=${raw.length}, isJson=${raw.startsWith("{")}). Replace it with base64 of gatepass-sa.json and redeploy.`,
    );
  }
  initializeApp({ credential: cert(serviceAccount) });
}

class ApiError extends Error {
  constructor(
    public readonly status: number,
    public readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

function todayKolkata(): string {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: KOLKATA_TZ,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date());
  const y = parts.find((p) => p.type === "year")?.value ?? "1970";
  const m = parts.find((p) => p.type === "month")?.value ?? "01";
  const d = parts.find((p) => p.type === "day")?.value ?? "01";
  return `${y}-${m}-${d}`;
}

function isValidDateString(value: unknown): value is string {
  if (typeof value !== "string" || !DATE_RE.test(value)) return false;
  const [y, m, d] = value.split("-").map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d;
}

function normalizeSecId(raw: unknown): string {
  if (typeof raw !== "string") throw new ApiError(400, "invalid-argument", "SEC ID is required.");
  const trimmed = raw.trim().toUpperCase();
  if (!/^[A-Z0-9]{4,32}$/.test(trimmed)) {
    throw new ApiError(400, "invalid-argument", "Enter a valid SEC ID.");
  }
  return trimmed;
}

function requireReason(raw: unknown, label = "Reason"): string {
  if (typeof raw !== "string" || !raw.trim()) {
    throw new ApiError(400, "invalid-argument", `${label} is required.`);
  }
  return raw.trim();
}

function validateDateRange(fromRaw: unknown, toRaw: unknown): { fromDate: string; toDate: string } {
  if (!isValidDateString(fromRaw) || !isValidDateString(toRaw)) {
    throw new ApiError(400, "invalid-argument", "Dates must be YYYY-MM-DD.");
  }
  if (fromRaw > toRaw) {
    throw new ApiError(400, "invalid-argument", "From date cannot be after To date.");
  }
  return { fromDate: fromRaw, toDate: toRaw };
}

function computeDeviceIdFromSpki(spkiBase64: string): string {
  const der = Buffer.from(spkiBase64, "base64");
  if (der.length < 32) throw new Error("Invalid public key.");
  createPublicKey({ key: der, format: "der", type: "spki" });
  return createHash("sha256").update(der).digest("base64url");
}

function verifyDeviceSignature(spkiBase64: string, payload: string, signatureBase64: string): boolean {
  try {
    const publicKey = createPublicKey({
      key: Buffer.from(spkiBase64, "base64"),
      format: "der",
      type: "spki",
    });
    return cryptoVerify(
      "sha256",
      Buffer.from(payload, "utf8"),
      { key: publicKey, dsaEncoding: "ieee-p1363" },
      Buffer.from(signatureBase64, "base64"),
    );
  } catch {
    return false;
  }
}

function resolveWebAuthnContext(req: IncomingMessage): { rpID: string; origin: string } {
  const originHeader = typeof req.headers.origin === "string" ? req.headers.origin : "";
  if (originHeader) {
    try {
      const url = new URL(originHeader);
      return { rpID: url.hostname, origin: url.origin };
    } catch {
      // ignore
    }
  }
  const hostHeader = typeof req.headers.host === "string" ? req.headers.host : "localhost";
  const hostname = hostHeader.split(":")[0] || "localhost";
  return { rpID: hostname, origin: `https://${hostHeader}` };
}

function extractClientIp(req: IncomingMessage): string {
  const forwarded = req.headers["x-forwarded-for"];
  const raw = typeof forwarded === "string"
    ? forwarded.split(",")[0].trim()
    : Array.isArray(forwarded) && forwarded.length > 0
      ? forwarded[0].split(",")[0].trim()
      : req.socket?.remoteAddress ?? "";
  return raw.startsWith("::ffff:") ? raw.slice(7) : raw;
}

function haversineMeters(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const R = 6371000;
  const dLat = toRad(lat2 - lat1);
  const dLon = toRad(lon2 - lon1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

async function readJsonBody(req: IncomingMessage & { body?: unknown }): Promise<Record<string, unknown>> {
  if (req.body && typeof req.body === "object") {
    return req.body as Record<string, unknown>;
  }
  const chunks: Buffer[] = [];
  for await (const chunk of req) {
    chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  }
  const text = Buffer.concat(chunks).toString("utf8");
  return text ? (JSON.parse(text) as Record<string, unknown>) : {};
}

function applyCors(req: IncomingMessage, res: ServerResponse) {
  const origin = typeof req.headers.origin === "string" ? req.headers.origin : "";
  if (
    ALLOWED_ORIGINS.has(origin) ||
    origin.startsWith("http://localhost:") ||
    origin.startsWith("http://127.0.0.1:")
  ) {
    res.setHeader("Access-Control-Allow-Origin", origin);
  }
  res.setHeader("Vary", "Origin");
  res.setHeader("Access-Control-Allow-Methods", "POST, OPTIONS");
  res.setHeader("Access-Control-Allow-Headers", "Content-Type, Authorization");
}

function sendJson(res: ServerResponse, status: number, body: unknown) {
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json");
  res.end(JSON.stringify(body));
}

async function requireStaff(token: DecodedIdToken, roles: string[]) {
  if (typeof token.role !== "string" || !roles.includes(token.role)) {
    throw new ApiError(403, "permission-denied", "Insufficient permissions.");
  }
  const staffId = typeof token.staffId === "string" ? token.staffId : "STAFF";
  let name = typeof token.name === "string" ? token.name : "";
  if (!name) {
    const user = await getAuth().getUser(token.uid);
    name = user.displayName ?? staffId;
  }
  return { uid: token.uid, staffId, name };
}

function requireStudent(token: DecodedIdToken): { uid: string; secId: string } {
  if (token.role !== "student" || typeof token.secId !== "string") {
    throw new ApiError(403, "permission-denied", "Only students can perform this action.");
  }
  return { uid: token.uid, secId: token.secId };
}

export default async function handler(
  req: IncomingMessage & { body?: unknown },
  res: ServerResponse,
) {
  applyCors(req, res);
  if (req.method === "OPTIONS") {
    res.statusCode = 204;
    res.end();
    return;
  }
  if (req.method !== "POST") {
    sendJson(res, 405, { code: "method-not-allowed", message: "Use POST." });
    return;
  }

  try {
    ensureAdmin();
    const authHeader = req.headers.authorization;
    if (typeof authHeader !== "string" || !authHeader.startsWith("Bearer ")) {
      throw new ApiError(401, "unauthenticated", "Sign in first.");
    }
    const idToken = authHeader.slice(7).trim();
    const decoded = await getAuth().verifyIdToken(idToken);
    const body = await readJsonBody(req);
    const action = typeof body.action === "string" ? body.action : "";
    const data = (body.data && typeof body.data === "object" ? body.data : {}) as Record<string, unknown>;
    const db = getFirestore();

    const result = await dispatchAction({ action, data, decoded, req, db });
    sendJson(res, 200, { result });
  } catch (err) {
    if (err instanceof ApiError) {
      sendJson(res, err.status, { code: err.code, message: err.message });
      return;
    }
    const msg = err instanceof Error ? err.message : "Internal error";
    sendJson(res, 500, { code: "internal", message: msg });
  }
}

async function dispatchAction(ctx: {
  action: string;
  data: Record<string, unknown>;
  decoded: DecodedIdToken;
  req: IncomingMessage;
  db: FirebaseFirestore.Firestore;
}): Promise<unknown> {
  const { action, data, decoded, req, db } = ctx;
  const nowIso = new Date().toISOString();

  switch (action) {
    case "grantLeave": {
      const actor = await requireStaff(decoded, ["warden"]);
      const secId = normalizeSecId(data.secId);
      const { fromDate, toDate } = validateDateRange(data.fromDate, data.toDate);
      const reason = requireReason(data.reason);
      const leaveType = data.leaveType === "medical" ? "medical" : "standard";
      if (leaveType === "medical" && fromDate !== toDate) {
        throw new ApiError(400, "invalid-argument", "1-day medical leave must have the same From and To date.");
      }

      const studentRef = db.collection("students").doc(secId);
      const leaveRef = db.collection("leaves").doc();
      await db.runTransaction(async (tx) => {
        const studentSnap = await tx.get(studentRef);
        if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
        const student = studentSnap.data()!;
        if (student.status !== "Entered") {
          throw new ApiError(400, "failed-precondition", `${secId} is currently "${student.status}".`);
        }
        tx.set(leaveRef, {
          secId,
          studentName: student.name,
          studentYear: student.year,
          fromDate,
          toDate,
          reason,
          leaveType,
          status: "granted",
          grantedBy: { uid: actor.uid, staffId: actor.staffId, name: actor.name },
          grantedAt: FieldValue.serverTimestamp(),
          history: [{
            action: "granted",
            byStaffId: actor.staffId,
            byName: actor.name,
            note: `${leaveType === "medical" ? "Medical leave" : "Leave"} ${fromDate} to ${toDate}: ${reason}`,
            at: nowIso,
          }],
          lateReason: null,
          clearedBy: null,
          clearedAt: null,
          updatedAt: FieldValue.serverTimestamp(),
        });
        tx.update(studentRef, {
          status: "Leave granted",
          activeLeaveId: leaveRef.id,
          lateReturnAlert: false,
          updatedAt: FieldValue.serverTimestamp(),
        });
      });
      return { leaveId: leaveRef.id, secId };
    }

    case "grantFestivalLeave": {
      const actor = await requireStaff(decoded, ["warden"]);
      const { fromDate, toDate } = validateDateRange(data.fromDate, data.toDate);
      const reason = requireReason(data.reason);
      const rawYears = Array.isArray(data.years) ? data.years : [];
      const years = [...new Set(rawYears.map(Number))].filter((y) => Number.isInteger(y) && y >= 1 && y <= 4);
      if (years.length === 0) throw new ApiError(400, "invalid-argument", "Select at least one year (1-4).");
      const rawExcluded = Array.isArray(data.excludeSecIds) ? data.excludeSecIds : [];
      const excluded = new Set(rawExcluded.filter((v): v is string => typeof v === "string").map((v) => v.trim().toUpperCase()).filter(Boolean));

      const snap = await db.collection("students").where("year", "in", years).get();
      const eligible: Array<{ id: string; name: string; year: number }> = [];
      const skippedSecIds: string[] = [];
      for (const doc of snap.docs) {
        const s = doc.data();
        if (excluded.has(doc.id) || s.status !== "Entered") {
          skippedSecIds.push(doc.id);
        } else {
          eligible.push({ id: doc.id, name: String(s.name), year: Number(s.year) });
        }
      }
      for (let i = 0; i < eligible.length; i += 200) {
        const batch = db.batch();
        for (const student of eligible.slice(i, i + 200)) {
          const leaveRef = db.collection("leaves").doc();
          batch.set(leaveRef, {
            secId: student.id,
            studentName: student.name,
            studentYear: student.year,
            fromDate,
            toDate,
            reason,
            leaveType: "festival",
            status: "granted",
            grantedBy: { uid: actor.uid, staffId: actor.staffId, name: actor.name },
            grantedAt: FieldValue.serverTimestamp(),
            history: [{
              action: "granted",
              byStaffId: actor.staffId,
              byName: actor.name,
              note: `Festival leave ${fromDate} to ${toDate}: ${reason}`,
              at: nowIso,
            }],
            lateReason: null,
            clearedBy: null,
            clearedAt: null,
            updatedAt: FieldValue.serverTimestamp(),
          });
          batch.update(db.collection("students").doc(student.id), {
            status: "Leave granted",
            activeLeaveId: leaveRef.id,
            lateReturnAlert: false,
            updatedAt: FieldValue.serverTimestamp(),
          });
        }
        await batch.commit();
      }
      return { grantedCount: eligible.length, skippedCount: skippedSecIds.length, skippedSecIds };
    }

    case "editLeave": {
      const actor = await requireStaff(decoded, ["warden"]);
      const leaveId = typeof data.leaveId === "string" ? data.leaveId.trim() : "";
      if (!leaveId) throw new ApiError(400, "invalid-argument", "Leave ID is required.");
      const { fromDate, toDate } = validateDateRange(data.fromDate, data.toDate);
      const reason = requireReason(data.reason);
      const leaveRef = db.collection("leaves").doc(leaveId);
      await db.runTransaction(async (tx) => {
        const snap = await tx.get(leaveRef);
        if (!snap.exists) throw new ApiError(404, "not-found", "Leave record not found.");
        const leave = snap.data()!;
        if (!["granted", "active", "not_entered"].includes(String(leave.status))) {
          throw new ApiError(400, "failed-precondition", "Only active or granted leaves can be edited.");
        }
        const nextFromDate = leave.status === "granted" ? fromDate : String(leave.fromDate);
        if (nextFromDate > toDate) throw new ApiError(400, "invalid-argument", "To date cannot be before From date.");
        const history = Array.isArray(leave.history) ? [...leave.history] : [];
        history.push({ action: "edited", byStaffId: actor.staffId, byName: actor.name, note: `Updated to ${nextFromDate} – ${toDate}: ${reason}`, at: nowIso });
        tx.update(leaveRef, { fromDate: nextFromDate, toDate, reason, history, updatedAt: FieldValue.serverTimestamp() });
      });
      return { ok: true, leaveId };
    }

    case "cancelLeave": {
      const actor = await requireStaff(decoded, ["warden"]);
      const leaveId = typeof data.leaveId === "string" ? data.leaveId.trim() : "";
      if (!leaveId) throw new ApiError(400, "invalid-argument", "Leave ID is required.");
      const note = typeof data.reason === "string" && data.reason.trim() ? data.reason.trim() : "Cancelled by warden";
      const leaveRef = db.collection("leaves").doc(leaveId);
      await db.runTransaction(async (tx) => {
        const snap = await tx.get(leaveRef);
        if (!snap.exists) throw new ApiError(404, "not-found", "Leave record not found.");
        const leave = snap.data()!;
        if (leave.status !== "granted") throw new ApiError(400, "failed-precondition", "Only 'Leave granted' passes can be cancelled.");
        const history = Array.isArray(leave.history) ? [...leave.history] : [];
        history.push({ action: "cancelled", byStaffId: actor.staffId, byName: actor.name, note, at: nowIso });
        tx.update(leaveRef, { status: "cancelled", history, updatedAt: FieldValue.serverTimestamp() });
        tx.update(db.collection("students").doc(String(leave.secId)), { status: "Entered", activeLeaveId: null, lateReturnAlert: false, updatedAt: FieldValue.serverTimestamp() });
      });
      return { ok: true, leaveId };
    }

    case "syncOverdueLeaves": {
      await requireStaff(decoded, ["warden"]);
      const today = todayKolkata();
      const activeSnap = await db.collection("leaves").where("status", "==", "active").get();
      const overdue = activeSnap.docs.filter((doc) => String(doc.data().toDate) < today);
      for (let i = 0; i < overdue.length; i += 200) {
        const batch = db.batch();
        for (const doc of overdue.slice(i, i + 200)) {
          const leave = doc.data();
          const history = Array.isArray(leave.history) ? [...leave.history] : [];
          history.push({ action: "not_entered", byStaffId: "SYSTEM", byName: "Gate System", note: `Leave ended on ${leave.toDate} (Asia/Kolkata) without return`, at: nowIso });
          batch.update(doc.ref, { status: "not_entered", history, updatedAt: FieldValue.serverTimestamp() });
          batch.update(db.collection("students").doc(String(leave.secId)), { status: "Not entered", lateReturnAlert: true, updatedAt: FieldValue.serverTimestamp() });
        }
        await batch.commit();
      }
      return { markedCount: overdue.length, today };
    }

    case "clearLateReturn": {
      const actor = await requireStaff(decoded, ["warden"]);
      const secId = normalizeSecId(data.secId);
      const reason = requireReason(data.reason, "Late return reason");
      const studentRef = db.collection("students").doc(secId);
      await db.runTransaction(async (tx) => {
        const studentSnap = await tx.get(studentRef);
        if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
        const student = studentSnap.data()!;
        if (student.status !== "Not entered") throw new ApiError(400, "failed-precondition", `${secId} is not in Not entered status.`);
        const activeLeaveId = typeof student.activeLeaveId === "string" ? student.activeLeaveId : null;
        if (activeLeaveId) {
          const leaveRef = db.collection("leaves").doc(activeLeaveId);
          const leaveSnap = await tx.get(leaveRef);
          if (leaveSnap.exists) {
            const leave = leaveSnap.data()!;
            const history = Array.isArray(leave.history) ? [...leave.history] : [];
            history.push({ action: "late_cleared", byStaffId: actor.staffId, byName: actor.name, note: reason, at: nowIso });
            tx.update(leaveRef, { status: "returned", lateReason: reason, clearedBy: { staffId: actor.staffId, name: actor.name }, clearedAt: FieldValue.serverTimestamp(), history, updatedAt: FieldValue.serverTimestamp() });
          }
        }
        tx.update(studentRef, { status: "Entered", activeLeaveId: null, lateReturnAlert: false, updatedAt: FieldValue.serverTimestamp() });
      });
      return { ok: true, secId };
    }

    case "resetStudentDevice": {
      const actor = await requireStaff(decoded, ["warden"]);
      const secId = normalizeSecId(data.secId);
      const studentRef = db.collection("students").doc(secId);
      const studentSnap = await studentRef.get();
      if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
      const devicesSnap = await db.collection("devices").where("secId", "==", secId).get();
      const batch = db.batch();
      for (const doc of devicesSnap.docs) batch.delete(doc.ref);
      batch.update(studentRef, { deviceId: null, deviceResetBy: actor.staffId, deviceResetAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp() });
      await batch.commit();
      return { ok: true, secId, removedDevices: devicesSnap.size };
    }

    case "promoteStudents": {
      await requireStaff(decoded, ["warden"]);
      const rawYears = Array.isArray(data.fromYears) ? data.fromYears : [1, 2, 3];
      const fromYears = [...new Set(rawYears.map(Number))].filter((y) => Number.isInteger(y) && y >= 1 && y <= 3);
      if (fromYears.length === 0) throw new ApiError(400, "invalid-argument", "Select at least one year from 1 to 3.");
      const snap = await db.collection("students").where("year", "in", fromYears).get();
      let promotedCount = 0;
      for (let i = 0; i < snap.docs.length; i += 400) {
        const batch = db.batch();
        for (const doc of snap.docs.slice(i, i + 400)) {
          batch.update(doc.ref, { year: Number(doc.data().year) + 1, updatedAt: FieldValue.serverTimestamp() });
          promotedCount += 1;
        }
        await batch.commit();
      }
      return { promotedCount };
    }

    case "updateGateConfig": {
      await requireStaff(decoded, ["warden"]);
      const rawIps = Array.isArray(data.campusWifiPublicIps) ? data.campusWifiPublicIps : [];
      const campusWifiPublicIps = [...new Set(rawIps.filter((v): v is string => typeof v === "string").map((v) => v.trim()).filter(Boolean))];
      const lat = data.gateLatitude == null ? null : Number(data.gateLatitude);
      const lon = data.gateLongitude == null ? null : Number(data.gateLongitude);
      if ((lat !== null && !Number.isFinite(lat)) || (lon !== null && !Number.isFinite(lon)) || ((lat === null) !== (lon === null))) {
        throw new ApiError(400, "invalid-argument", "Invalid gate coordinates.");
      }
      const radius = Number(data.radiusMeters ?? 150);
      const radiusMeters = Number.isFinite(radius) && radius >= 10 && radius <= 5000 ? radius : 150;
      await db.collection("config").doc("gate").set({
        campusWifiPublicIps,
        gateLatitude: lat,
        gateLongitude: lon,
        radiusMeters,
        timezone: "Asia/Kolkata",
        qrTtlSeconds: 30,
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
      return { ok: true, detectedIp: extractClientIp(req) };
    }

    case "issueGateQrToken": {
      const actor = await requireStaff(decoded, ["watchman", "warden"]);
      const configSnap = await db.collection("config").doc("gate").get();
      const configuredTtl = Number(configSnap.data()?.qrTtlSeconds ?? 30);
      const ttlSeconds = Number.isFinite(configuredTtl) && configuredTtl >= 10 && configuredTtl <= 120 ? configuredTtl : 30;
      const token = randomBytes(24).toString("base64url");
      const nowMs = Date.now();
      const expiresAtMs = nowMs + ttlSeconds * 1000;
      await db.collection("gateQrTokens").doc(token).set({
        token,
        issuedByUid: actor.uid,
        issuedByStaffId: actor.staffId,
        issuedAtMs: nowMs,
        expiresAtMs,
        createdAt: FieldValue.serverTimestamp(),
      });
      return { token, expiresAtMs, ttlSeconds };
    }

    case "beginDeviceRegistration": {
      const { uid, secId } = requireStudent(decoded);
      const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
      if (!deviceId) throw new ApiError(400, "invalid-argument", "Device key ID is required.");
      const studentSnap = await db.collection("students").doc(secId).get();
      if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
      const student = studentSnap.data()!;
      if (typeof student.deviceId === "string" && student.deviceId.length > 0 && student.deviceId !== deviceId) {
        throw new ApiError(400, "failed-precondition", "Another device is already registered to this SEC ID. Ask the warden to reset it.");
      }
      const existingDeviceSnap = await db.collection("devices").doc(deviceId).get();
      if (existingDeviceSnap.exists && existingDeviceSnap.data()?.secId !== secId) {
        throw new ApiError(400, "failed-precondition", "This device is already registered to another SEC ID.");
      }
      const { rpID, origin } = resolveWebAuthnContext(req);
      const options = await generateRegistrationOptions({
        rpName: "Sairam Hostel Gate Pass",
        rpID,
        userName: secId,
        userDisplayName: String(student.name),
        attestationType: "none",
        authenticatorSelection: { authenticatorAttachment: "platform", userVerification: "required", residentKey: "preferred" },
      });
      await db.collection("webauthnChallenges").doc(uid).set({
        type: "registration",
        challenge: options.challenge,
        secId,
        deviceId,
        rpID,
        origin,
        expiresAtMs: Date.now() + 5 * 60 * 1000,
        createdAt: FieldValue.serverTimestamp(),
      });
      return { options };
    }

    case "finishDeviceRegistration": {
      const { uid, secId } = requireStudent(decoded);
      const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
      const publicKeySpkiBase64 = typeof data.publicKeySpkiBase64 === "string" ? data.publicKeySpkiBase64.trim() : "";
      const attestationResponse = data.attestationResponse as RegistrationResponseJSON | undefined;
      if (!deviceId || !publicKeySpkiBase64 || !attestationResponse) {
        throw new ApiError(400, "invalid-argument", "Missing registration payload.");
      }
      if (computeDeviceIdFromSpki(publicKeySpkiBase64) !== deviceId) {
        throw new ApiError(400, "invalid-argument", "Device ID does not match public key.");
      }
      const challengeRef = db.collection("webauthnChallenges").doc(uid);
      const challengeSnap = await challengeRef.get();
      if (!challengeSnap.exists) throw new ApiError(400, "failed-precondition", "Registration challenge expired.");
      const challengeData = challengeSnap.data()!;
      await challengeRef.delete();
      if (challengeData.type !== "registration" || challengeData.secId !== secId || challengeData.deviceId !== deviceId || Date.now() > Number(challengeData.expiresAtMs ?? 0)) {
        throw new ApiError(400, "failed-precondition", "Registration challenge is invalid or expired.");
      }
      const verification = await verifyRegistrationResponse({
        response: attestationResponse,
        expectedChallenge: String(challengeData.challenge),
        expectedOrigin: String(challengeData.origin),
        expectedRPID: String(challengeData.rpID),
        requireUserVerification: true,
      });
      if (!verification.verified || !verification.registrationInfo) {
        throw new ApiError(403, "permission-denied", "Platform authenticator verification failed.");
      }
      const { credential } = verification.registrationInfo;
      const credentialPublicKeyBase64 = Buffer.from(credential.publicKey).toString("base64");
      const studentRef = db.collection("students").doc(secId);
      const deviceRef = db.collection("devices").doc(deviceId);
      await db.runTransaction(async (tx) => {
        const studentSnap = await tx.get(studentRef);
        const deviceSnap = await tx.get(deviceRef);
        if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
        const existingStudentDevice = studentSnap.data()?.deviceId;
        if (typeof existingStudentDevice === "string" && existingStudentDevice.length > 0 && existingStudentDevice !== deviceId) {
          throw new ApiError(400, "failed-precondition", "Another device is already registered to this SEC ID.");
        }
        if (deviceSnap.exists && deviceSnap.data()?.secId !== secId) {
          throw new ApiError(400, "failed-precondition", "This device is already bound to another SEC ID.");
        }
        tx.set(deviceRef, {
          deviceId,
          secId,
          uid,
          publicKeySpkiBase64,
          credentialId: credential.id,
          credentialPublicKeyBase64,
          counter: credential.counter,
          transports: credential.transports ?? [],
          createdAt: FieldValue.serverTimestamp(),
          updatedAt: FieldValue.serverTimestamp(),
        });
        tx.update(studentRef, { deviceId, updatedAt: FieldValue.serverTimestamp() });
      });
      return { ok: true, deviceId };
    }

    case "beginGateScanAssertion": {
      const { uid, secId } = requireStudent(decoded);
      const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
      if (!deviceId) throw new ApiError(400, "invalid-argument", "Device is not registered on this browser.");
      const studentSnap = await db.collection("students").doc(secId).get();
      if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
      if (studentSnap.data()?.deviceId !== deviceId) {
        throw new ApiError(400, "failed-precondition", "This browser is not the registered device for your SEC ID.");
      }
      const deviceSnap = await db.collection("devices").doc(deviceId).get();
      if (!deviceSnap.exists || deviceSnap.data()?.secId !== secId) {
        throw new ApiError(400, "failed-precondition", "Registered device not found.");
      }
      const device = deviceSnap.data()!;
      const { rpID, origin } = resolveWebAuthnContext(req);
      const transports = Array.isArray(device.transports) ? (device.transports as AuthenticatorTransportFuture[]) : undefined;
      const options = await generateAuthenticationOptions({
        rpID,
        allowCredentials: [{ id: String(device.credentialId), transports }],
        userVerification: "required",
      });
      await db.collection("webauthnChallenges").doc(uid).set({
        type: "authentication",
        challenge: options.challenge,
        secId,
        deviceId,
        rpID,
        origin,
        expiresAtMs: Date.now() + 2 * 60 * 1000,
        createdAt: FieldValue.serverTimestamp(),
      });
      return { options };
    }

    case "scanGateQr": {
      const { uid, secId } = requireStudent(decoded);
      const token = typeof data.token === "string" ? data.token.trim() : "";
      const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
      const signatureBase64 = typeof data.signatureBase64 === "string" ? data.signatureBase64.trim() : "";
      const assertionResponse = data.assertionResponse as AuthenticationResponseJSON | undefined;
      const latitude = typeof data.latitude === "number" && Number.isFinite(data.latitude) ? data.latitude : null;
      const longitude = typeof data.longitude === "number" && Number.isFinite(data.longitude) ? data.longitude : null;
      if (!token || !deviceId || !signatureBase64 || !assertionResponse) {
        throw new ApiError(400, "invalid-argument", "QR token, device signature, and biometric/PIN verification are required.");
      }
      const deviceRef = db.collection("devices").doc(deviceId);
      const deviceSnap = await deviceRef.get();
      if (!deviceSnap.exists || deviceSnap.data()?.secId !== secId) {
        throw new ApiError(403, "permission-denied", "Unrecognized device.");
      }
      const device = deviceSnap.data()!;
      if (!verifyDeviceSignature(String(device.publicKeySpkiBase64), `${token}|${deviceId}`, signatureBase64)) {
        throw new ApiError(403, "permission-denied", "Device signature verification failed.");
      }
      const challengeRef = db.collection("webauthnChallenges").doc(uid);
      const challengeSnap = await challengeRef.get();
      if (!challengeSnap.exists) throw new ApiError(400, "failed-precondition", "Biometric/PIN verification expired.");
      const challengeData = challengeSnap.data()!;
      await challengeRef.delete();
      if (challengeData.type !== "authentication" || challengeData.secId !== secId || challengeData.deviceId !== deviceId || Date.now() > Number(challengeData.expiresAtMs ?? 0)) {
        throw new ApiError(400, "failed-precondition", "Biometric/PIN challenge invalid or expired.");
      }
      const authVerification = await verifyAuthenticationResponse({
        response: assertionResponse,
        expectedChallenge: String(challengeData.challenge),
        expectedOrigin: String(challengeData.origin),
        expectedRPID: String(challengeData.rpID),
        requireUserVerification: true,
        credential: {
          id: String(device.credentialId),
          publicKey: Buffer.from(String(device.credentialPublicKeyBase64), "base64"),
          counter: Number(device.counter ?? 0),
          transports: Array.isArray(device.transports) ? (device.transports as AuthenticatorTransportFuture[]) : undefined,
        },
      });
      if (!authVerification.verified) throw new ApiError(403, "permission-denied", "Biometric/PIN verification failed.");
      await deviceRef.update({ counter: authVerification.authenticationInfo.newCounter, updatedAt: FieldValue.serverTimestamp() });

      const configSnap = await db.collection("config").doc("gate").get();
      const config = configSnap.data() ?? {};
      const allowedIps = Array.isArray(config.campusWifiPublicIps) ? config.campusWifiPublicIps.map(String) : [];
      const gateLat = typeof config.gateLatitude === "number" ? config.gateLatitude : null;
      const gateLon = typeof config.gateLongitude === "number" ? config.gateLongitude : null;
      const radiusMeters = typeof config.radiusMeters === "number" ? config.radiusMeters : 150;
      if (allowedIps.length === 0 && (gateLat === null || gateLon === null)) {
        throw new ApiError(400, "failed-precondition", "Gate location is not configured. Ask the warden to set it in Gate location.");
      }
      const clientIp = extractClientIp(req);
      const ipAllowed = allowedIps.includes(clientIp);
      let gpsAllowed = false;
      let distanceMeters: number | null = null;
      if (!ipAllowed && gateLat !== null && gateLon !== null && latitude !== null && longitude !== null) {
        distanceMeters = haversineMeters(latitude, longitude, gateLat, gateLon);
        gpsAllowed = distanceMeters <= radiusMeters;
      }

      const nowMs = Date.now();
      const today = todayKolkata();
      const tokenRef = db.collection("gateQrTokens").doc(token);
      const studentRef = db.collection("students").doc(secId);
      const logRef = db.collection("gateLogs").doc();

      return db.runTransaction(async (tx) => {
        const tokenSnap = await tx.get(tokenRef);
        const studentSnap = await tx.get(studentRef);
        if (!studentSnap.exists) throw new ApiError(404, "not-found", `Student ${secId} not found.`);
        const student = studentSnap.data()!;
        if (student.deviceId !== deviceId) throw new ApiError(403, "permission-denied", "This device is not bound to your SEC ID.");
        const studentName = String(student.name);
        const studentYear = Number(student.year);
        const currentStatus = String(student.status);
        const activeLeaveId = typeof student.activeLeaveId === "string" ? student.activeLeaveId : null;

        const writeLog = (p: { allowed: boolean; action: string; resultStatus: string; reason: string }) => {
          tx.set(logRef, {
            secId,
            studentName,
            studentYear,
            allowed: p.allowed,
            action: p.action,
            resultStatus: p.resultStatus,
            reason: p.reason,
            leaveId: activeLeaveId,
            deviceId,
            clientIp,
            distanceMeters: distanceMeters !== null ? Math.round(distanceMeters) : null,
            scannedAt: FieldValue.serverTimestamp(),
            scannedAtMs: nowMs,
          });
          return { allowed: p.allowed, action: p.action, status: p.resultStatus, reason: p.reason, secId, studentName, studentYear };
        };

        if (!ipAllowed && !gpsAllowed) {
          return writeLog({
            allowed: false,
            action: "blocked_location",
            resultStatus: currentStatus,
            reason: distanceMeters !== null
              ? `Outside gate radius (${Math.round(distanceMeters)}m > ${radiusMeters}m) and not on campus Wi-Fi.`
              : "Not on campus Wi-Fi and GPS location unavailable.",
          });
        }
        if (!tokenSnap.exists) return writeLog({ allowed: false, action: "blocked_invalid_qr", resultStatus: currentStatus, reason: "Invalid gate QR code." });
        if (nowMs > Number(tokenSnap.data()!.expiresAtMs ?? 0)) return writeLog({ allowed: false, action: "blocked_expired_qr", resultStatus: currentStatus, reason: "Gate QR expired (30s limit)." });
        if (currentStatus === "Entered") return writeLog({ allowed: false, action: "exit_blocked_no_leave", resultStatus: "Entered", reason: "No leave granted." });
        if (currentStatus === "Not entered") return writeLog({ allowed: false, action: "entry_blocked_late", resultStatus: "Not entered", reason: "Late return blocked. Warden must clear it." });
        if (!activeLeaveId) return writeLog({ allowed: false, action: "blocked_no_active_leave", resultStatus: currentStatus, reason: "No active leave record found." });

        const leaveRef = db.collection("leaves").doc(activeLeaveId);
        const leaveSnap = await tx.get(leaveRef);
        if (!leaveSnap.exists) return writeLog({ allowed: false, action: "blocked_missing_leave", resultStatus: currentStatus, reason: "Leave record not found." });
        const leave = leaveSnap.data()!;
        const fromDate = String(leave.fromDate);
        const toDate = String(leave.toDate);
        const history = Array.isArray(leave.history) ? [...leave.history] : [];

        if (currentStatus === "Leave granted") {
          if (today < fromDate) return writeLog({ allowed: false, action: "exit_blocked_early", resultStatus: "Leave granted", reason: `Leave starts on ${fromDate}.` });
          if (today > toDate) return writeLog({ allowed: false, action: "exit_blocked_expired_leave", resultStatus: "Leave granted", reason: `Leave ended on ${toDate}.` });
          history.push({ action: "exited", byStaffId: "GATE", byName: "Gate QR", note: `Exited gate on ${today}`, at: nowIso });
          tx.update(leaveRef, { status: "active", history, updatedAt: FieldValue.serverTimestamp() });
          tx.update(studentRef, { status: "On leave", updatedAt: FieldValue.serverTimestamp() });
          return writeLog({ allowed: true, action: "exit", resultStatus: "On leave", reason: `Exit allowed (${fromDate} to ${toDate}).` });
        }
        if (currentStatus === "On leave") {
          if (today > toDate) {
            history.push({ action: "not_entered", byStaffId: "GATE", byName: "Gate QR", note: `Late return on ${today}`, at: nowIso });
            tx.update(leaveRef, { status: "not_entered", history, updatedAt: FieldValue.serverTimestamp() });
            tx.update(studentRef, { status: "Not entered", lateReturnAlert: true, updatedAt: FieldValue.serverTimestamp() });
            return writeLog({ allowed: false, action: "entry_blocked_late", resultStatus: "Not entered", reason: `Late return: leave ended on ${toDate}.` });
          }
          history.push({ action: "returned", byStaffId: "GATE", byName: "Gate QR", note: `Entered gate on ${today}`, at: nowIso });
          tx.update(leaveRef, { status: "returned", history, updatedAt: FieldValue.serverTimestamp() });
          tx.update(studentRef, { status: "Entered", activeLeaveId: null, lateReturnAlert: false, updatedAt: FieldValue.serverTimestamp() });
          return writeLog({ allowed: true, action: "entry", resultStatus: "Entered", reason: "Entry allowed. Welcome back." });
        }
        return writeLog({ allowed: false, action: "blocked_unknown_state", resultStatus: currentStatus, reason: `Cannot scan while "${currentStatus}".` });
      });
    }

    default:
      throw new ApiError(404, "not-found", `Unknown action: ${action}`);
  }
}
