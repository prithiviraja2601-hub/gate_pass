/**
 * Idempotent, non-destructive Firebase Admin SDK migration script for production.
 *
 * - Never reads or deploys seed/local-accounts.json plaintext passwords.
 * - Never deletes existing Auth users or Firestore documents.
 * - Never overwrites passwords of existing Auth users.
 * - Generates fresh random passwords for newly created accounts and writes them
 *   to an output file OUTSIDE the repository (--out C:\keys\initial-credentials.csv).
 *
 * Usage (preview first with --dry-run):
 *   $env:GOOGLE_APPLICATION_CREDENTIALS="C:\keys\gatepass-sa.json"
 *   node scripts/migrate-production-auth.mjs --project gatepass-2652c --dry-run
 *   node scripts/migrate-production-auth.mjs --project gatepass-2652c --out C:\keys\initial-credentials.csv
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
const EMAIL_DOMAIN = "gatepass.local";

function fail(message) {
  console.error(`ERROR: ${message}`);
  process.exit(1);
}

function parseArgs(argv) {
  const args = {
    project: process.env.GCLOUD_PROJECT || process.env.GOOGLE_CLOUD_PROJECT || "gatepass-2652c",
    csv: path.join(repoRoot, "seed", "students.csv"),
    out: "",
    dryRun: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    if (flag === "--dry-run") {
      args.dryRun = true;
    } else if (flag === "--project" && argv[i + 1]) {
      args.project = argv[++i];
    } else if (flag === "--csv" && argv[i + 1]) {
      args.csv = path.resolve(argv[++i]);
    } else if (flag === "--out" && argv[i + 1]) {
      args.out = path.resolve(argv[++i]);
    }
  }
  return args;
}

function isInsideRepo(targetPath) {
  const rel = path.relative(repoRoot, targetPath);
  return rel !== "" && !rel.startsWith("..") && !path.isAbsolute(rel);
}

function randomStrongPassword() {
  return randomBytes(15).toString("base64url");
}

function readStudentsCsv(filePath) {
  if (!fs.existsSync(filePath)) {
    fail(`CSV file not found: ${filePath}`);
  }
  const lines = fs
    .readFileSync(filePath, "utf8")
    .split(/\r?\n/)
    .filter((line) => line.trim());
  const [header, ...rows] = lines;
  if (header !== "sec_id,name,year,leave_status") {
    fail("Unexpected CSV header. Expected: sec_id,name,year,leave_status");
  }
  const students = [];
  const seen = new Set();
  for (const row of rows) {
    const parts = row.split(",");
    if (parts.length !== 4) fail(`Malformed CSV row: ${row}`);
    const secId = parts[0].trim().toUpperCase();
    const name = parts[1].trim();
    const year = Number(parts[2].trim());
    if (!/^[A-Z0-9]{4,32}$/.test(secId)) fail(`Invalid SEC ID: ${secId}`);
    if (!name) fail(`Missing name for ${secId}`);
    if (!Number.isInteger(year) || year < 1 || year > 4) {
      fail(`Invalid year for ${secId}: ${parts[2]}`);
    }
    if (seen.has(secId)) fail(`Duplicate SEC ID in CSV: ${secId}`);
    seen.add(secId);
    students.push({ secId, name, year });
  }
  return students;
}

const args = parseArgs(process.argv.slice(2));

if (process.env.FIRESTORE_EMULATOR_HOST || process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  fail("Emulator env vars are set. Unset FIRESTORE_EMULATOR_HOST and FIREBASE_AUTH_EMULATOR_HOST for production migration.");
}
if (!args.project || args.project === "demo-project") {
  fail("Refusing to run production migration against demo-project.");
}
const credPath = process.env.GOOGLE_APPLICATION_CREDENTIALS;
if (!credPath || !fs.existsSync(credPath)) {
  fail("GOOGLE_APPLICATION_CREDENTIALS must point to your downloaded service account JSON file.");
}
if (isInsideRepo(credPath)) {
  fail("Move your service account JSON outside the repository before running.");
}
if (!args.dryRun) {
  if (!args.out) {
    fail("Provide --out <path-outside-repo> (e.g. C:\\keys\\initial-credentials.csv) to store newly generated passwords.");
  }
  if (isInsideRepo(args.out)) {
    fail("--out path must be OUTSIDE the repository so credentials are never committed.");
  }
}

const staffList = [
  { staffId: "WARDEN01", name: "Chief Warden", role: "warden" },
  { staffId: "GATE01", name: "Gate Watchman", role: "watchman" },
];
const students = readStudentsCsv(args.csv);

initializeApp({ projectId: args.project });
const auth = getAuth();
const db = getFirestore();

try {
  await db.collection("config").doc("gate").get();
} catch (error) {
  if (error?.code === 5) {
    fail(
      `Firestore database (default) does not exist in project "${args.project}". ` +
        `Open Firebase Console -> Build -> Firestore Database -> Create database (Production mode), then re-run.`,
    );
  }
  throw error;
}

const createdCredentials = [];
let existingCount = 0;
let createdCount = 0;

async function ensureAuthUser({ email, displayName, claims, idLabel, role }) {
  try {
    const existing = await auth.getUserByEmail(email);
    existingCount += 1;
    if (!args.dryRun) {
      await auth.setCustomUserClaims(existing.uid, claims);
      if (existing.displayName !== displayName) {
        await auth.updateUser(existing.uid, { displayName });
      }
    }
    return { uid: existing.uid, created: false };
  } catch (error) {
    if (error.code !== "auth/user-not-found") throw error;
    createdCount += 1;
    if (args.dryRun) {
      return { uid: "(dry-run)", created: true };
    }
    const password = randomStrongPassword();
    const created = await auth.createUser({
      email,
      password,
      displayName,
      emailVerified: true,
    });
    await auth.setCustomUserClaims(created.uid, claims);
    createdCredentials.push({ id: idLabel, role, email, password });
    return { uid: created.uid, created: true };
  }
}

console.log(`Project: ${args.project}`);
console.log(`Mode: ${args.dryRun ? "DRY RUN (no writes)" : "LIVE WRITE (non-destructive)"}`);
console.log(`Staff to check: ${staffList.length}, Students to check: ${students.length}`);

for (const member of staffList) {
  const email = `${member.staffId.toLowerCase()}@${EMAIL_DOMAIN}`;
  const { uid, created } = await ensureAuthUser({
    email,
    displayName: member.name,
    claims: { role: member.role, staffId: member.staffId },
    idLabel: member.staffId,
    role: member.role,
  });

  if (!args.dryRun) {
    await db
      .collection("staff")
      .doc(member.staffId)
      .set(
        {
          staffId: member.staffId,
          name: member.name,
          role: member.role,
          email,
          uid,
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true },
      );
  }
  console.log(`  [staff] ${member.staffId} (${member.role}) -> ${created ? "CREATE" : "UPDATE CLAIMS/PROFILE"}`);
}

for (const student of students) {
  const email = `${student.secId.toLowerCase()}@${EMAIL_DOMAIN}`;
  const { uid, created } = await ensureAuthUser({
    email,
    displayName: student.name,
    claims: { role: "student", secId: student.secId },
    idLabel: student.secId,
    role: "student",
  });

  if (!args.dryRun) {
    const docRef = db.collection("students").doc(student.secId);
    const snap = await docRef.get();
    const payload = {
      secId: student.secId,
      name: student.name,
      year: student.year,
      role: "student",
      uid,
      updatedAt: FieldValue.serverTimestamp(),
    };
    if (!snap.exists) {
      payload.status = "Entered";
    }
    await docRef.set(payload, { merge: true });
  }
  if (created || args.dryRun) {
    console.log(`  [student] ${student.secId} -> ${created ? "CREATE" : "KEEP EXISTING"}`);
  }
}

if (!args.dryRun && createdCredentials.length > 0) {
  fs.mkdirSync(path.dirname(args.out), { recursive: true });
  const lines = [
    "id,role,email,initial_password",
    ...createdCredentials.map((c) => `${c.id},${c.role},${c.email},${c.password}`),
  ];
  fs.writeFileSync(args.out, `${lines.join("\n")}\n`, { mode: 0o600 });
  console.log(`Saved ${createdCredentials.length} newly created initial passwords to ${args.out}`);
}

console.log(`Done. Existing users preserved: ${existingCount}. New users ${args.dryRun ? "to create" : "created"}: ${createdCount}.`);
