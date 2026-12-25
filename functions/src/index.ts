import { randomBytes } from "node:crypto";
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
} from "@simplewebauthn/server";
import { initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { CallableRequest, HttpsError, onCall, onRequest } from "firebase-functions/v2/https";

import { isValidDateString, todayKolkata } from "./dates";
import {
  AuthenticationResponseJSON,
  AuthenticatorTransportFuture,
  computeDeviceIdFromSpki,
  extractClientIp,
  haversineMeters,
  RegistrationResponseJSON,
  resolveWebAuthnContext,
  verifyDeviceSignature,
} from "./security";

initializeApp();

const db = getFirestore();
const auth = getAuth();

interface StaffActor {
  uid: string;
  staffId: string;
  name: string;
}

async function requireWarden(request: CallableRequest<unknown>): Promise<StaffActor> {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in first.");
  }
  const token = request.auth.token;
  if (token.role !== "warden") {
    throw new HttpsError("permission-denied", "Only the warden can perform this action.");
  }
  const staffId = typeof token.staffId === "string" ? token.staffId : "WARDEN";
  let name = typeof token.name === "string" ? token.name : "";
  if (!name) {
    const user = await auth.getUser(request.auth.uid);
    name = user.displayName ?? staffId;
  }
  return { uid: request.auth.uid, staffId, name };
}

function normalizeSecId(raw: unknown): string {
  if (typeof raw !== "string") {
    throw new HttpsError("invalid-argument", "SEC ID is required.");
  }
  const trimmed = raw.trim().toUpperCase();
  if (!/^[A-Z0-9]{4,32}$/.test(trimmed)) {
    throw new HttpsError("invalid-argument", "Enter a valid SEC ID.");
  }
  return trimmed;
}

function requireReason(raw: unknown, label = "Reason"): string {
  if (typeof raw !== "string" || !raw.trim()) {
    throw new HttpsError("invalid-argument", `${label} is required.`);
  }
  return raw.trim();
}

function validateDateRange(fromRaw: unknown, toRaw: unknown): { fromDate: string; toDate: string } {
  if (!isValidDateString(fromRaw) || !isValidDateString(toRaw)) {
    throw new HttpsError("invalid-argument", "Dates must be YYYY-MM-DD.");
  }
  if (fromRaw > toRaw) {
    throw new HttpsError("invalid-argument", "From date cannot be after To date.");
  }
  return { fromDate: fromRaw, toDate: toRaw };
}

/**
 * Emulator health check.
 * Student records are loaded only by functions/scripts/seed-emulator.mjs,
 * which refuses every project except the local demo-project emulator.
 */
export const health = onRequest((_req, res) => {
  res.status(200).json({ ok: true, service: "sairam-gate-pass" });
});

/**
 * Grants leave (standard or 1-day medical) to a single student.
 */
export const grantLeave = onCall(async (request) => {
  const actor = await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const secId = normalizeSecId(data.secId);
  const { fromDate, toDate } = validateDateRange(data.fromDate, data.toDate);
  const reason = requireReason(data.reason);
  const leaveType = data.leaveType === "medical" ? "medical" : "standard";

  if (leaveType === "medical" && fromDate !== toDate) {
    throw new HttpsError("invalid-argument", "1-day medical leave must have the same From and To date.");
  }

  const studentRef = db.collection("students").doc(secId);
  const leaveRef = db.collection("leaves").doc();
  const nowIso = new Date().toISOString();

  await db.runTransaction(async (tx) => {
    const studentSnap = await tx.get(studentRef);
    if (!studentSnap.exists) {
      throw new HttpsError("not-found", `Student ${secId} not found.`);
    }
    const student = studentSnap.data()!;
    if (student.status !== "Entered") {
      throw new HttpsError(
        "failed-precondition",
        `${secId} is currently "${student.status}". Edit, cancel, or clear the current leave first.`,
      );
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
      history: [
        {
          action: "granted",
          byStaffId: actor.staffId,
          byName: actor.name,
          note: `${leaveType === "medical" ? "Medical leave" : "Leave"} ${fromDate} to ${toDate}: ${reason}`,
          at: nowIso,
        },
      ],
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
});

/**
 * One-tap festival leave for all students in the selected years (1-4),
 * excluding specified SEC IDs.
 */
export const grantFestivalLeave = onCall(async (request) => {
  const actor = await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const { fromDate, toDate } = validateDateRange(data.fromDate, data.toDate);
  const reason = requireReason(data.reason);

  const rawYears = Array.isArray(data.years) ? data.years : [];
  const years = [...new Set(rawYears.map(Number))].filter(
    (y) => Number.isInteger(y) && y >= 1 && y <= 4,
  );
  if (years.length === 0) {
    throw new HttpsError("invalid-argument", "Select at least one year (1-4).");
  }

  const rawExcluded = Array.isArray(data.excludeSecIds) ? data.excludeSecIds : [];
  const excluded = new Set(
    rawExcluded
      .filter((v): v is string => typeof v === "string")
      .map((v) => v.trim().toUpperCase())
      .filter(Boolean),
  );

  const studentsSnap = await db.collection("students").where("year", "in", years).get();
  const eligible: Array<{ id: string; name: string; year: number }> = [];
  const skippedSecIds: string[] = [];

  for (const doc of studentsSnap.docs) {
    const s = doc.data();
    if (excluded.has(doc.id)) {
      skippedSecIds.push(doc.id);
      continue;
    }
    if (s.status !== "Entered") {
      skippedSecIds.push(doc.id);
      continue;
    }
    eligible.push({ id: doc.id, name: String(s.name), year: Number(s.year) });
  }

  const nowIso = new Date().toISOString();
  // Each student requires 2 writes (leave + student update). Keep <= 200 students per batch.
  for (let i = 0; i < eligible.length; i += 200) {
    const chunk = eligible.slice(i, i + 200);
    const batch = db.batch();
    for (const student of chunk) {
      const leaveRef = db.collection("leaves").doc();
      const studentRef = db.collection("students").doc(student.id);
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
        history: [
          {
            action: "granted",
            byStaffId: actor.staffId,
            byName: actor.name,
            note: `Festival leave ${fromDate} to ${toDate}: ${reason}`,
            at: nowIso,
          },
        ],
        lateReason: null,
        clearedBy: null,
        clearedAt: null,
        updatedAt: FieldValue.serverTimestamp(),
      });
      batch.update(studentRef, {
        status: "Leave granted",
        activeLeaveId: leaveRef.id,
        lateReturnAlert: false,
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  return {
    grantedCount: eligible.length,
    skippedCount: skippedSecIds.length,
    skippedSecIds,
  };
});

/**
 * Edits an existing granted/active/not_entered leave.
 */
export const editLeave = onCall(async (request) => {
  const actor = await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const leaveId = typeof data.leaveId === "string" ? data.leaveId.trim() : "";
  if (!leaveId) {
    throw new HttpsError("invalid-argument", "Leave ID is required.");
  }
  const { fromDate, toDate } = validateDateRange(data.fromDate, data.toDate);
  const reason = requireReason(data.reason);
  const nowIso = new Date().toISOString();

  const leaveRef = db.collection("leaves").doc(leaveId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(leaveRef);
    if (!snap.exists) {
      throw new HttpsError("not-found", "Leave record not found.");
    }
    const leave = snap.data()!;
    if (!["granted", "active", "not_entered"].includes(String(leave.status))) {
      throw new HttpsError("failed-precondition", "Only active or granted leaves can be edited.");
    }
    const nextFromDate = leave.status === "granted" ? fromDate : String(leave.fromDate);
    if (nextFromDate > toDate) {
      throw new HttpsError("invalid-argument", "To date cannot be before the original From date.");
    }

    const history = Array.isArray(leave.history) ? [...leave.history] : [];
    history.push({
      action: "edited",
      byStaffId: actor.staffId,
      byName: actor.name,
      note: `Updated to ${nextFromDate} – ${toDate}: ${reason}`,
      at: nowIso,
    });

    tx.update(leaveRef, {
      fromDate: nextFromDate,
      toDate,
      reason,
      history,
      updatedAt: FieldValue.serverTimestamp(),
    });
  });

  return { ok: true, leaveId };
});

/**
 * Cancels a granted leave before the student has exited.
 */
export const cancelLeave = onCall(async (request) => {
  const actor = await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const leaveId = typeof data.leaveId === "string" ? data.leaveId.trim() : "";
  if (!leaveId) {
    throw new HttpsError("invalid-argument", "Leave ID is required.");
  }
  const note = typeof data.reason === "string" && data.reason.trim()
    ? data.reason.trim()
    : "Cancelled by warden";
  const nowIso = new Date().toISOString();

  const leaveRef = db.collection("leaves").doc(leaveId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(leaveRef);
    if (!snap.exists) {
      throw new HttpsError("not-found", "Leave record not found.");
    }
    const leave = snap.data()!;
    if (leave.status !== "granted") {
      throw new HttpsError(
        "failed-precondition",
        "Only leaves in 'Leave granted' state can be cancelled.",
      );
    }

    const studentRef = db.collection("students").doc(String(leave.secId));
    const history = Array.isArray(leave.history) ? [...leave.history] : [];
    history.push({
      action: "cancelled",
      byStaffId: actor.staffId,
      byName: actor.name,
      note,
      at: nowIso,
    });

    tx.update(leaveRef, {
      status: "cancelled",
      history,
      updatedAt: FieldValue.serverTimestamp(),
    });
    tx.update(studentRef, {
      status: "Entered",
      activeLeaveId: null,
      lateReturnAlert: false,
      updatedAt: FieldValue.serverTimestamp(),
    });
  });

  return { ok: true, leaveId };
});

/**
 * Marks any active leaves whose toDate < today (Asia/Kolkata) as Not entered.
 */
export const syncOverdueLeaves = onCall(async (request) => {
  await requireWarden(request);
  const today = todayKolkata();
  const activeSnap = await db.collection("leaves").where("status", "==", "active").get();

  const overdue = activeSnap.docs.filter((doc) => String(doc.data().toDate) < today);
  if (overdue.length === 0) {
    return { markedCount: 0, today };
  }

  const nowIso = new Date().toISOString();
  for (let i = 0; i < overdue.length; i += 200) {
    const chunk = overdue.slice(i, i + 200);
    const batch = db.batch();
    for (const doc of chunk) {
      const leave = doc.data();
      const history = Array.isArray(leave.history) ? [...leave.history] : [];
      history.push({
        action: "not_entered",
        byStaffId: "SYSTEM",
        byName: "Gate System",
        note: `Leave ended on ${leave.toDate} (Asia/Kolkata) without return`,
        at: nowIso,
      });
      batch.update(doc.ref, {
        status: "not_entered",
        history,
        updatedAt: FieldValue.serverTimestamp(),
      });
      batch.update(db.collection("students").doc(String(leave.secId)), {
        status: "Not entered",
        lateReturnAlert: true,
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }

  return { markedCount: overdue.length, today };
});

/**
 * Records a late-return reason and clears a Not entered student back to Entered.
 */
export const clearLateReturn = onCall(async (request) => {
  const actor = await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const secId = normalizeSecId(data.secId);
  const reason = requireReason(data.reason, "Late return reason");
  const nowIso = new Date().toISOString();

  const studentRef = db.collection("students").doc(secId);
  await db.runTransaction(async (tx) => {
    const studentSnap = await tx.get(studentRef);
    if (!studentSnap.exists) {
      throw new HttpsError("not-found", `Student ${secId} not found.`);
    }
    const student = studentSnap.data()!;
    if (student.status !== "Not entered") {
      throw new HttpsError("failed-precondition", `${secId} is not in Not entered status.`);
    }

    const activeLeaveId = typeof student.activeLeaveId === "string" ? student.activeLeaveId : null;
    if (activeLeaveId) {
      const leaveRef = db.collection("leaves").doc(activeLeaveId);
      const leaveSnap = await tx.get(leaveRef);
      if (leaveSnap.exists) {
        const leave = leaveSnap.data()!;
        const history = Array.isArray(leave.history) ? [...leave.history] : [];
        history.push({
          action: "late_cleared",
          byStaffId: actor.staffId,
          byName: actor.name,
          note: reason,
          at: nowIso,
        });
        tx.update(leaveRef, {
          status: "returned",
          lateReason: reason,
          clearedBy: { staffId: actor.staffId, name: actor.name },
          clearedAt: FieldValue.serverTimestamp(),
          history,
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
    }

    tx.update(studentRef, {
      status: "Entered",
      activeLeaveId: null,
      lateReturnAlert: false,
      updatedAt: FieldValue.serverTimestamp(),
    });
  });

  return { ok: true, secId };
});

/**
 * Resets a student's registered device so they can bind a new one.
 */
export const resetStudentDevice = onCall(async (request) => {
  const actor = await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const secId = normalizeSecId(data.secId);

  const studentRef = db.collection("students").doc(secId);
  const studentSnap = await studentRef.get();
  if (!studentSnap.exists) {
    throw new HttpsError("not-found", `Student ${secId} not found.`);
  }

  const devicesSnap = await db.collection("devices").where("secId", "==", secId).get();
  const batch = db.batch();
  for (const doc of devicesSnap.docs) {
    batch.delete(doc.ref);
  }
  batch.update(studentRef, {
    deviceId: null,
    deviceResetBy: actor.staffId,
    deviceResetAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  await batch.commit();

  return { ok: true, secId, removedDevices: devicesSnap.size };
});

/**
 * Promotes students in selected years (1, 2, 3) to the next year.
 * Year 4 students stay at Year 4 (or are left untouched).
 */
export const promoteStudents = onCall(async (request) => {
  await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const rawYears = Array.isArray(data.fromYears) ? data.fromYears : [1, 2, 3];
  const fromYears = [...new Set(rawYears.map(Number))].filter(
    (y) => Number.isInteger(y) && y >= 1 && y <= 3,
  );

  if (fromYears.length === 0) {
    throw new HttpsError("invalid-argument", "Select at least one year from 1 to 3 to promote.");
  }

  const snap = await db.collection("students").where("year", "in", fromYears).get();
  let promotedCount = 0;

  for (let i = 0; i < snap.docs.length; i += 400) {
    const chunk = snap.docs.slice(i, i + 400);
    const batch = db.batch();
    for (const doc of chunk) {
      const currentYear = Number(doc.data().year);
      batch.update(doc.ref, {
        year: currentYear + 1,
        updatedAt: FieldValue.serverTimestamp(),
      });
      promotedCount += 1;
    }
    await batch.commit();
  }

  return { promotedCount };
});

async function requireGateStaff(request: CallableRequest<unknown>): Promise<StaffActor> {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in first.");
  }
  const token = request.auth.token;
  if (token.role !== "watchman" && token.role !== "warden") {
    throw new HttpsError("permission-denied", "Only the watchman or warden can issue gate QR tokens.");
  }
  const staffId = typeof token.staffId === "string" ? token.staffId : "GATE";
  let name = typeof token.name === "string" ? token.name : "";
  if (!name) {
    const user = await auth.getUser(request.auth.uid);
    name = user.displayName ?? staffId;
  }
  return { uid: request.auth.uid, staffId, name };
}

function requireStudent(request: CallableRequest<unknown>): { uid: string; secId: string } {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Sign in first.");
  }
  const token = request.auth.token;
  if (token.role !== "student" || typeof token.secId !== "string") {
    throw new HttpsError("permission-denied", "Only students can scan the gate QR.");
  }
  return { uid: request.auth.uid, secId: token.secId };
}

/**
 * Issues a short-lived (30s) gate QR token for the Watchman screen.
 */
export const issueGateQrToken = onCall(async (request) => {
  const actor = await requireGateStaff(request);
  const configSnap = await db.collection("config").doc("gate").get();
  const configuredTtl = Number(configSnap.data()?.qrTtlSeconds ?? 30);
  const ttlSeconds = Number.isFinite(configuredTtl) && configuredTtl >= 10 && configuredTtl <= 120
    ? configuredTtl
    : 30;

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
});

/**
 * Updates gate location / Wi-Fi IP config (warden only).
 */
export const updateGateConfig = onCall(async (request) => {
  await requireWarden(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const rawIps = Array.isArray(data.campusWifiPublicIps) ? data.campusWifiPublicIps : [];
  const campusWifiPublicIps = [
    ...new Set(
      rawIps
        .filter((v): v is string => typeof v === "string")
        .map((v) => v.trim())
        .filter(Boolean),
    ),
  ];

  const lat = data.gateLatitude === null || data.gateLatitude === undefined
    ? null
    : Number(data.gateLatitude);
  const lon = data.gateLongitude === null || data.gateLongitude === undefined
    ? null
    : Number(data.gateLongitude);
  if ((lat !== null && !Number.isFinite(lat)) || (lon !== null && !Number.isFinite(lon))) {
    throw new HttpsError("invalid-argument", "Invalid gate coordinates.");
  }
  if ((lat === null) !== (lon === null)) {
    throw new HttpsError("invalid-argument", "Provide both gateLatitude and gateLongitude, or neither.");
  }

  const radius = Number(data.radiusMeters ?? 150);
  const radiusMeters = Number.isFinite(radius) && radius >= 10 && radius <= 5000 ? radius : 150;

  await db.collection("config").doc("gate").set(
    {
      campusWifiPublicIps,
      gateLatitude: lat,
      gateLongitude: lon,
      radiusMeters,
      timezone: "Asia/Kolkata",
      qrTtlSeconds: 30,
      updatedAt: FieldValue.serverTimestamp(),
    },
    { merge: true },
  );

  const detectedIp = extractClientIp(request.rawRequest.headers, request.rawRequest.ip);
  return { ok: true, detectedIp };
});

/**
 * Starts WebAuthn + WebCrypto device registration for the signed-in student.
 */
export const beginDeviceRegistration = onCall(async (request) => {
  const { uid, secId } = requireStudent(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
  if (!deviceId) {
    throw new HttpsError("invalid-argument", "Device key ID is required.");
  }

  const studentSnap = await db.collection("students").doc(secId).get();
  if (!studentSnap.exists) {
    throw new HttpsError("not-found", `Student ${secId} not found.`);
  }
  const student = studentSnap.data()!;
  if (typeof student.deviceId === "string" && student.deviceId.length > 0) {
    if (student.deviceId !== deviceId) {
      throw new HttpsError(
        "failed-precondition",
        "Another device is already registered to this SEC ID. Ask the warden to reset it.",
      );
    }
  }

  const existingDeviceSnap = await db.collection("devices").doc(deviceId).get();
  if (existingDeviceSnap.exists && existingDeviceSnap.data()?.secId !== secId) {
    throw new HttpsError(
      "failed-precondition",
      "This device is already registered to another SEC ID.",
    );
  }

  const { rpID, origin } = resolveWebAuthnContext(request.rawRequest.headers);
  const options = await generateRegistrationOptions({
    rpName: "Sairam Hostel Gate Pass",
    rpID,
    userName: secId,
    userDisplayName: String(student.name),
    attestationType: "none",
    authenticatorSelection: {
      authenticatorAttachment: "platform",
      userVerification: "required",
      residentKey: "preferred",
    },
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
});

/**
 * Verifies WebAuthn registration + WebCrypto public key and binds 1 device <-> 1 SEC ID.
 */
export const finishDeviceRegistration = onCall(async (request) => {
  const { uid, secId } = requireStudent(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
  const publicKeySpkiBase64 = typeof data.publicKeySpkiBase64 === "string"
    ? data.publicKeySpkiBase64.trim()
    : "";
  const attestationResponse = data.attestationResponse as RegistrationResponseJSON | undefined;

  if (!deviceId || !publicKeySpkiBase64 || !attestationResponse) {
    throw new HttpsError("invalid-argument", "Missing registration payload.");
  }

  let derivedId: string;
  try {
    derivedId = computeDeviceIdFromSpki(publicKeySpkiBase64);
  } catch {
    throw new HttpsError("invalid-argument", "Invalid device public key.");
  }
  if (derivedId !== deviceId) {
    throw new HttpsError("invalid-argument", "Device ID does not match public key.");
  }

  const challengeRef = db.collection("webauthnChallenges").doc(uid);
  const challengeSnap = await challengeRef.get();
  if (!challengeSnap.exists) {
    throw new HttpsError("failed-precondition", "Registration challenge expired. Try again.");
  }
  const challengeData = challengeSnap.data()!;
  await challengeRef.delete();

  if (
    challengeData.type !== "registration" ||
    challengeData.secId !== secId ||
    challengeData.deviceId !== deviceId ||
    Date.now() > Number(challengeData.expiresAtMs ?? 0)
  ) {
    throw new HttpsError("failed-precondition", "Registration challenge is invalid or expired.");
  }

  const verification = await verifyRegistrationResponse({
    response: attestationResponse,
    expectedChallenge: String(challengeData.challenge),
    expectedOrigin: String(challengeData.origin),
    expectedRPID: String(challengeData.rpID),
    requireUserVerification: true,
  });

  if (!verification.verified || !verification.registrationInfo) {
    throw new HttpsError("permission-denied", "Platform authenticator verification failed.");
  }

  const { credential } = verification.registrationInfo;
  const credentialPublicKeyBase64 = Buffer.from(credential.publicKey).toString("base64");

  const studentRef = db.collection("students").doc(secId);
  const deviceRef = db.collection("devices").doc(deviceId);

  await db.runTransaction(async (tx) => {
    const studentSnap = await tx.get(studentRef);
    const deviceSnap = await tx.get(deviceRef);
    if (!studentSnap.exists) {
      throw new HttpsError("not-found", `Student ${secId} not found.`);
    }
    const existingStudentDevice = studentSnap.data()?.deviceId;
    if (typeof existingStudentDevice === "string" && existingStudentDevice.length > 0 && existingStudentDevice !== deviceId) {
      throw new HttpsError(
        "failed-precondition",
        "Another device is already registered to this SEC ID. Ask the warden to reset it.",
      );
    }
    if (deviceSnap.exists && deviceSnap.data()?.secId !== secId) {
      throw new HttpsError(
        "failed-precondition",
        "This device is already bound to another SEC ID.",
      );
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

    tx.update(studentRef, {
      deviceId,
      updatedAt: FieldValue.serverTimestamp(),
    });
  });

  return { ok: true, deviceId };
});

/**
 * Issues a WebAuthn assertion challenge before scanning the gate QR.
 */
export const beginGateScanAssertion = onCall(async (request) => {
  const { uid, secId } = requireStudent(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
  if (!deviceId) {
    throw new HttpsError("invalid-argument", "Device is not registered on this browser.");
  }

  const studentSnap = await db.collection("students").doc(secId).get();
  if (!studentSnap.exists) {
    throw new HttpsError("not-found", `Student ${secId} not found.`);
  }
  if (studentSnap.data()?.deviceId !== deviceId) {
    throw new HttpsError(
      "failed-precondition",
      "This browser is not the registered device for your SEC ID.",
    );
  }

  const deviceSnap = await db.collection("devices").doc(deviceId).get();
  if (!deviceSnap.exists || deviceSnap.data()?.secId !== secId) {
    throw new HttpsError("failed-precondition", "Registered device not found. Register this device first.");
  }
  const device = deviceSnap.data()!;
  const { rpID, origin } = resolveWebAuthnContext(request.rawRequest.headers);
  const transports = Array.isArray(device.transports)
    ? (device.transports as AuthenticatorTransportFuture[])
    : undefined;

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
});

/**
 * Validates device binding, WebCrypto signature, WebAuthn assertion,
 * campus IP / GPS location, and gate QR token on the server.
 */
export const scanGateQr = onCall(async (request) => {
  const { uid, secId } = requireStudent(request);
  const data = (request.data ?? {}) as Record<string, unknown>;
  const token = typeof data.token === "string" ? data.token.trim() : "";
  const deviceId = typeof data.deviceId === "string" ? data.deviceId.trim() : "";
  const signatureBase64 = typeof data.signatureBase64 === "string" ? data.signatureBase64.trim() : "";
  const assertionResponse = data.assertionResponse as AuthenticationResponseJSON | undefined;
  const latitude = typeof data.latitude === "number" && Number.isFinite(data.latitude)
    ? data.latitude
    : null;
  const longitude = typeof data.longitude === "number" && Number.isFinite(data.longitude)
    ? data.longitude
    : null;

  if (!token || !deviceId || !signatureBase64 || !assertionResponse) {
    throw new HttpsError(
      "invalid-argument",
      "QR token, registered device signature, and biometric/PIN verification are required.",
    );
  }

  // 1. Verify device binding & WebCrypto signature
  const deviceRef = db.collection("devices").doc(deviceId);
  const deviceSnap = await deviceRef.get();
  if (!deviceSnap.exists || deviceSnap.data()?.secId !== secId) {
    throw new HttpsError(
      "permission-denied",
      "Unrecognized device. Register your device first or ask the warden to reset it.",
    );
  }
  const device = deviceSnap.data()!;
  const sigValid = verifyDeviceSignature({
    spkiBase64: String(device.publicKeySpkiBase64),
    payload: `${token}|${deviceId}`,
    signatureBase64,
  });
  if (!sigValid) {
    throw new HttpsError("permission-denied", "Device signature verification failed.");
  }

  // 2. Verify WebAuthn platform authenticator assertion (userVerification: required)
  const challengeRef = db.collection("webauthnChallenges").doc(uid);
  const challengeSnap = await challengeRef.get();
  if (!challengeSnap.exists) {
    throw new HttpsError("failed-precondition", "Biometric/PIN verification expired. Scan again.");
  }
  const challengeData = challengeSnap.data()!;
  await challengeRef.delete();

  if (
    challengeData.type !== "authentication" ||
    challengeData.secId !== secId ||
    challengeData.deviceId !== deviceId ||
    Date.now() > Number(challengeData.expiresAtMs ?? 0)
  ) {
    throw new HttpsError("failed-precondition", "Biometric/PIN challenge invalid or expired.");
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
      transports: Array.isArray(device.transports)
        ? (device.transports as AuthenticatorTransportFuture[])
        : undefined,
    },
  });

  if (!authVerification.verified) {
    throw new HttpsError("permission-denied", "Biometric/PIN verification failed.");
  }

  await deviceRef.update({
    counter: authVerification.authenticationInfo.newCounter,
    updatedAt: FieldValue.serverTimestamp(),
  });

  // 3. Verify location: Campus Wi-Fi public IP OR GPS within radiusMeters of gate
  const configSnap = await db.collection("config").doc("gate").get();
  const config = configSnap.data() ?? {};
  const allowedIps = Array.isArray(config.campusWifiPublicIps)
    ? config.campusWifiPublicIps.map(String)
    : [];
  const gateLat = typeof config.gateLatitude === "number" ? config.gateLatitude : null;
  const gateLon = typeof config.gateLongitude === "number" ? config.gateLongitude : null;
  const radiusMeters = typeof config.radiusMeters === "number" ? config.radiusMeters : 150;

  if (allowedIps.length === 0 && (gateLat === null || gateLon === null)) {
    throw new HttpsError(
      "failed-precondition",
      "Gate location is not configured. Ask the warden to set campus Wi-Fi IP or gate GPS in Gate settings.",
    );
  }

  const clientIp = extractClientIp(request.rawRequest.headers, request.rawRequest.ip);
  const ipAllowed = allowedIps.includes(clientIp);
  let gpsAllowed = false;
  let distanceMeters: number | null = null;
  if (!ipAllowed && gateLat !== null && gateLon !== null && latitude !== null && longitude !== null) {
    distanceMeters = haversineMeters(latitude, longitude, gateLat, gateLon);
    gpsAllowed = distanceMeters <= radiusMeters;
  }

  const nowMs = Date.now();
  const today = todayKolkata();
  const nowIso = new Date(nowMs).toISOString();

  const tokenRef = db.collection("gateQrTokens").doc(token);
  const studentRef = db.collection("students").doc(secId);
  const logRef = db.collection("gateLogs").doc();

  const outcome = await db.runTransaction(async (tx) => {
    const tokenSnap = await tx.get(tokenRef);
    const studentSnap = await tx.get(studentRef);

    if (!studentSnap.exists) {
      throw new HttpsError("not-found", `Student ${secId} not found.`);
    }

    const student = studentSnap.data()!;
    if (student.deviceId !== deviceId) {
      throw new HttpsError(
        "permission-denied",
        "This device is not bound to your SEC ID.",
      );
    }

    const studentName = String(student.name);
    const studentYear = Number(student.year);
    const currentStatus = String(student.status);
    const activeLeaveId = typeof student.activeLeaveId === "string" ? student.activeLeaveId : null;

    const writeLog = (params: {
      allowed: boolean;
      action: string;
      resultStatus: string;
      reason: string;
    }) => {
      tx.set(logRef, {
        secId,
        studentName,
        studentYear,
        allowed: params.allowed,
        action: params.action,
        resultStatus: params.resultStatus,
        reason: params.reason,
        leaveId: activeLeaveId,
        deviceId,
        clientIp,
        distanceMeters: distanceMeters !== null ? Math.round(distanceMeters) : null,
        scannedAt: FieldValue.serverTimestamp(),
        scannedAtMs: nowMs,
      });
      return {
        allowed: params.allowed,
        action: params.action,
        status: params.resultStatus,
        reason: params.reason,
        secId,
        studentName,
        studentYear,
      };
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

    if (!tokenSnap.exists) {
      return writeLog({
        allowed: false,
        action: "blocked_invalid_qr",
        resultStatus: currentStatus,
        reason: "Invalid gate QR code. Scan the live QR at the gate.",
      });
    }

    const tokenData = tokenSnap.data()!;
    if (nowMs > Number(tokenData.expiresAtMs ?? 0)) {
      return writeLog({
        allowed: false,
        action: "blocked_expired_qr",
        resultStatus: currentStatus,
        reason: "Gate QR expired (30s limit). Wait for the next QR.",
      });
    }

    if (currentStatus === "Entered") {
      return writeLog({
        allowed: false,
        action: "exit_blocked_no_leave",
        resultStatus: "Entered",
        reason: "No leave granted. Only the warden can grant leave.",
      });
    }

    if (currentStatus === "Not entered") {
      return writeLog({
        allowed: false,
        action: "entry_blocked_late",
        resultStatus: "Not entered",
        reason: "Late return blocked. Warden must record a reason and clear it.",
      });
    }

    if (!activeLeaveId) {
      return writeLog({
        allowed: false,
        action: "blocked_no_active_leave",
        resultStatus: currentStatus,
        reason: "No active leave record found.",
      });
    }

    const leaveRef = db.collection("leaves").doc(activeLeaveId);
    const leaveSnap = await tx.get(leaveRef);
    if (!leaveSnap.exists) {
      return writeLog({
        allowed: false,
        action: "blocked_missing_leave",
        resultStatus: currentStatus,
        reason: "Leave record not found.",
      });
    }

    const leave = leaveSnap.data()!;
    const fromDate = String(leave.fromDate);
    const toDate = String(leave.toDate);
    const history = Array.isArray(leave.history) ? [...leave.history] : [];

    if (currentStatus === "Leave granted") {
      if (today < fromDate) {
        return writeLog({
          allowed: false,
          action: "exit_blocked_early",
          resultStatus: "Leave granted",
          reason: `Leave starts on ${fromDate} (Asia/Kolkata).`,
        });
      }
      if (today > toDate) {
        return writeLog({
          allowed: false,
          action: "exit_blocked_expired_leave",
          resultStatus: "Leave granted",
          reason: `Leave ended on ${toDate}. Ask the warden to update or cancel it.`,
        });
      }

      history.push({
        action: "exited",
        byStaffId: "GATE",
        byName: "Gate QR",
        note: `Exited gate on ${today}`,
        at: nowIso,
      });

      tx.update(leaveRef, {
        status: "active",
        history,
        updatedAt: FieldValue.serverTimestamp(),
      });
      tx.update(studentRef, {
        status: "On leave",
        updatedAt: FieldValue.serverTimestamp(),
      });

      return writeLog({
        allowed: true,
        action: "exit",
        resultStatus: "On leave",
        reason: `Exit allowed (${fromDate} to ${toDate}).`,
      });
    }

    if (currentStatus === "On leave") {
      if (today > toDate) {
        history.push({
          action: "not_entered",
          byStaffId: "GATE",
          byName: "Gate QR",
          note: `Late return on ${today} (leave ended ${toDate})`,
          at: nowIso,
        });
        tx.update(leaveRef, {
          status: "not_entered",
          history,
          updatedAt: FieldValue.serverTimestamp(),
        });
        tx.update(studentRef, {
          status: "Not entered",
          lateReturnAlert: true,
          updatedAt: FieldValue.serverTimestamp(),
        });

        return writeLog({
          allowed: false,
          action: "entry_blocked_late",
          resultStatus: "Not entered",
          reason: `Late return: leave ended on ${toDate}. Warden must record a reason and clear it.`,
        });
      }

      history.push({
        action: "returned",
        byStaffId: "GATE",
        byName: "Gate QR",
        note: `Entered gate on ${today}`,
        at: nowIso,
      });
      tx.update(leaveRef, {
        status: "returned",
        history,
        updatedAt: FieldValue.serverTimestamp(),
      });
      tx.update(studentRef, {
        status: "Entered",
        activeLeaveId: null,
        lateReturnAlert: false,
        updatedAt: FieldValue.serverTimestamp(),
      });

      return writeLog({
        allowed: true,
        action: "entry",
        resultStatus: "Entered",
        reason: "Entry allowed. Welcome back.",
      });
    }

    return writeLog({
      allowed: false,
      action: "blocked_unknown_state",
      resultStatus: currentStatus,
      reason: `Cannot scan while status is "${currentStatus}".`,
    });
  });

  return outcome;
});
