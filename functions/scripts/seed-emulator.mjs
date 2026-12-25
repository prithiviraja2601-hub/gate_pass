/**
 * Loads seed/students.csv into the local Firebase emulators only.
 * Passwords are generated into seed/local-accounts.json, which is gitignored.
 * This script is not a Cloud Function and is excluded from deploy.
 */
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { FieldValue, getFirestore } from "firebase-admin/firestore";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "..", "..");
const csvPath = path.join(repoRoot, "seed", "students.csv");
const accountsPath = path.join(repoRoot, "seed", "local-accounts.json");
const expectedCount = 61;
const projectId = "demo-project";

function isLocalHost(value) {
  if (!value) return true;
  const host = value.split(":")[0];
  return host === "127.0.0.1" || host === "localhost" || host === "[::1]";
}

function refuse(message) {
  console.error(message);
  process.exit(1);
}

if (
  !isLocalHost(process.env.FIRESTORE_EMULATOR_HOST) ||
  !isLocalHost(process.env.FIREBASE_AUTH_EMULATOR_HOST)
) {
  refuse("Refusing to seed. Emulator hosts must be localhost.");
}

const requestedProject =
  process.env.GCLOUD_PROJECT || process.env.GOOGLE_CLOUD_PROJECT || projectId;
if (requestedProject !== projectId) {
  refuse(
    `Refusing to seed project "${requestedProject}". This script only loads the local ${projectId} emulator.`,
  );
}

process.env.FIRESTORE_EMULATOR_HOST ||= "127.0.0.1:8080";
process.env.FIREBASE_AUTH_EMULATOR_HOST ||= "127.0.0.1:9099";

function randomPassword() {
  return randomBytes(12).toString("base64url");
}

function readStudents(file) {
  if (!fs.existsSync(file)) {
    refuse(`Missing ${file}. The CSV stays on this machine and is not bundled.`);
  }
  const lines = fs.readFileSync(file, "utf8").split(/\r?\n/).filter((line) => line.trim());
  const [header, ...rows] = lines;
  if (header !== "sec_id,name,year,leave_status") {
    refuse("Unexpected CSV header. Expected sec_id,name,year,leave_status.");
  }
  const students = [];
  const seen = new Set();
  for (const row of rows) {
    const parts = row.split(",");
    if (parts.length !== 4) refuse(`Bad CSV row: ${row}`);
    const [secId, name, yearText] = parts;
    // leave_status is ignored. Every student starts as Entered.
    const year = Number(yearText);
    if (!/^[A-Z0-9]{4,32}$/.test(secId)) refuse(`Bad SEC ID: ${secId}`);
    if (!name.trim()) refuse(`Missing name for ${secId}`);
    if (!Number.isInteger(year) || year < 1 || year > 4) {
      refuse(`Year for ${secId} must be 1 to 4.`);
    }
    if (seen.has(secId)) refuse(`Duplicate SEC ID: ${secId}`);
    seen.add(secId);
    students.push({ secId, name: name.trim(), year });
  }
  if (students.length !== expectedCount) {
    refuse(`Expected ${expectedCount} unique SEC IDs, found ${students.length}.`);
  }
  return students;
}

function accountsFor(students) {
  let existing = { staff: [], students: [] };
  if (fs.existsSync(accountsPath)) {
    existing = JSON.parse(fs.readFileSync(accountsPath, "utf8"));
  }
  const previousStudent = new Map(
    (existing.students ?? []).map((row) => [row.secId, row.password]),
  );
  const previousStaff = new Map(
    (existing.staff ?? []).map((row) => [row.staffId, row.password]),
  );
  const staff = [
    { staffId: "WARDEN01", name: "Chief Warden", role: "warden" },
    { staffId: "GATE01", name: "Gate Watchman", role: "watchman" },
  ].map((member) => ({
    ...member,
    password: previousStaff.get(member.staffId) || randomPassword(),
  }));
  const data = {
    warning: "Local emulator only. Do not commit this file.",
    emailDomain: "gatepass.local",
    staff,
    students: students.map((student) => ({
      secId: student.secId,
      password: previousStudent.get(student.secId) || randomPassword(),
    })),
  };
  fs.writeFileSync(accountsPath, `${JSON.stringify(data, null, 2)}\n`);
  return data;
}

async function emulatorIsUp(hostPort) {
  try {
    const response = await fetch(`http://${hostPort}/`, {
      signal: AbortSignal.timeout(3000),
    });
    return response.status < 500;
  } catch {
    return false;
  }
}

async function upsertUser(auth, { email, password, displayName, claims }) {
  let user;
  try {
    user = await auth.getUserByEmail(email);
    await auth.updateUser(user.uid, { password, displayName });
  } catch (error) {
    if (error.code !== "auth/user-not-found") throw error;
    user = await auth.createUser({
      email,
      password,
      displayName,
      emailVerified: true,
    });
  }
  await auth.setCustomUserClaims(user.uid, claims);
  return user;
}

const students = readStudents(csvPath);

if (!(await emulatorIsUp(process.env.FIRESTORE_EMULATOR_HOST))) {
  refuse(
    `Firestore emulator is not running at ${process.env.FIRESTORE_EMULATOR_HOST}. Start it with: firebase emulators:start --only auth,firestore`,
  );
}
if (!(await emulatorIsUp(process.env.FIREBASE_AUTH_EMULATOR_HOST))) {
  refuse(
    `Auth emulator is not running at ${process.env.FIREBASE_AUTH_EMULATOR_HOST}. Start it with: firebase emulators:start --only auth,firestore`,
  );
}

const accounts = accountsFor(students);

initializeApp({ projectId });
const auth = getAuth();
const db = getFirestore();

const studentPassword = new Map(accounts.students.map((row) => [row.secId, row.password]));
const uids = new Map();

for (const student of students) {
  const user = await upsertUser(auth, {
    email: `${student.secId.toLowerCase()}@gatepass.local`,
    password: studentPassword.get(student.secId),
    displayName: student.name,
    claims: { role: "student", secId: student.secId },
  });
  uids.set(student.secId, user.uid);
}

for (const member of accounts.staff) {
  await upsertUser(auth, {
    email: `${member.staffId.toLowerCase()}@gatepass.local`,
    password: member.password,
    displayName: member.name,
    claims: { role: member.role, staffId: member.staffId },
  });
}

const batch = db.batch();
for (const student of students) {
  batch.set(db.collection("students").doc(student.secId), {
    secId: student.secId,
    name: student.name,
    year: student.year,
    status: "Entered",
    uid: uids.get(student.secId),
    updatedAt: FieldValue.serverTimestamp(),
  });
}
await batch.commit();

const extras = await db.collection("students").get();
const extraBatch = db.batch();
let removed = 0;
for (const doc of extras.docs) {
  if (!uids.has(doc.id)) {
    extraBatch.delete(doc.ref);
    removed += 1;
  }
}
if (removed > 0) await extraBatch.commit();

const configRef = db.collection("config").doc("gate");
const configSnap = await configRef.get();
if (!configSnap.exists) {
  await configRef.set({
    campusWifiPublicIps: [],
    gateLatitude: null,
    gateLongitude: null,
    radiusMeters: 150,
    timezone: "Asia/Kolkata",
    qrTtlSeconds: 30,
    updatedAt: FieldValue.serverTimestamp(),
  });
}

console.log(`Seeded ${students.length} students on the local emulator. Status: Entered.`);
if (removed > 0) console.log(`Removed ${removed} student rows that were not in the CSV.`);
console.log("Passwords are in seed/local-accounts.json (not committed).");
console.log("Staff:");
for (const member of accounts.staff) {
  console.log(`  ${member.role}  ${member.staffId}  ${member.password}`);
}
const sample = accounts.students[0];
console.log(`Student example: ${sample.secId}  ${sample.password}`);
