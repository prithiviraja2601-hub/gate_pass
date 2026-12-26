import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { after, before, beforeEach, describe, it } from "node:test";
import { fileURLToPath } from "node:url";

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from "@firebase/rules-unit-testing";
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  setDoc,
  updateDoc,
  where,
} from "firebase/firestore";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, "..", "..");
const rules = fs.readFileSync(path.join(repoRoot, "firestore.rules"), "utf8");

let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: "demo-rules-test",
    firestore: {
      rules,
      host: "127.0.0.1",
      port: 8080,
    },
  });
});

after(async () => {
  await testEnv?.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, "students", "22CS001"), {
      secId: "22CS001",
      name: "Student One",
      year: 2,
      status: "Entered",
    });
    await setDoc(doc(db, "students", "22CS002"), {
      secId: "22CS002",
      name: "Student Two",
      year: 2,
      status: "Leave granted",
    });
    await setDoc(doc(db, "staff", "WARDEN01"), {
      staffId: "WARDEN01",
      name: "Chief Warden",
      role: "warden",
    });
    await setDoc(doc(db, "staff", "GATE01"), {
      staffId: "GATE01",
      name: "Gate Watchman",
      role: "watchman",
    });
    await setDoc(doc(db, "leaves", "leave1"), {
      secId: "22CS001",
      fromDate: "2026-12-25",
      toDate: "2026-12-26",
      reason: "Home",
      status: "granted",
    });
    await setDoc(doc(db, "leaves", "leave2"), {
      secId: "22CS002",
      fromDate: "2026-12-25",
      toDate: "2026-12-26",
      reason: "Medical",
      status: "granted",
    });
    await setDoc(doc(db, "devices", "dev1"), {
      deviceId: "dev1",
      secId: "22CS001",
    });
    await setDoc(doc(db, "devices", "dev2"), {
      deviceId: "dev2",
      secId: "22CS002",
    });
    await setDoc(doc(db, "gateLogs", "log1"), {
      secId: "22CS001",
      allowed: true,
      resultStatus: "On leave",
    });
    await setDoc(doc(db, "config", "gate"), {
      radiusMeters: 150,
    });
    await setDoc(doc(db, "gateQrTokens", "tok1"), {
      token: "tok1",
    });
    await setDoc(doc(db, "webauthnChallenges", "uid1"), {
      challenge: "abc",
    });
  });
});

describe("Firestore security rules", () => {
  it("blocks unauthenticated reads and writes", async () => {
    const db = testEnv.unauthenticatedContext().firestore();
    await assertFails(getDoc(doc(db, "students", "22CS001")));
    await assertFails(getDoc(doc(db, "config", "gate")));
    await assertFails(setDoc(doc(db, "students", "22CS003"), { secId: "22CS003" }));
  });

  it("allows students to read only their own student, leave, and device docs", async () => {
    const db = testEnv
      .authenticatedContext("uid-s1", { role: "student", secId: "22CS001" })
      .firestore();

    const ownStudent = await assertSucceeds(getDoc(doc(db, "students", "22CS001")));
    assert.equal(ownStudent.data()?.secId, "22CS001");

    await assertSucceeds(getDoc(doc(db, "leaves", "leave1")));
    await assertSucceeds(
      getDocs(query(collection(db, "leaves"), where("secId", "==", "22CS001"))),
    );
    await assertSucceeds(getDoc(doc(db, "devices", "dev1")));
    await assertSucceeds(getDoc(doc(db, "config", "gate")));

    // Cannot read other students, other leaves, other devices, gateLogs, or server collections.
    await assertFails(getDoc(doc(db, "students", "22CS002")));
    await assertFails(getDocs(collection(db, "students")));
    await assertFails(getDoc(doc(db, "leaves", "leave2")));
    await assertFails(getDoc(doc(db, "devices", "dev2")));
    await assertFails(getDocs(collection(db, "gateLogs")));
    await assertFails(getDoc(doc(db, "gateQrTokens", "tok1")));
    await assertFails(getDoc(doc(db, "webauthnChallenges", "uid1")));
  });

  it("blocks all client writes even for warden and watchman", async () => {
    const studentDb = testEnv
      .authenticatedContext("uid-s1", { role: "student", secId: "22CS001" })
      .firestore();
    const wardenDb = testEnv
      .authenticatedContext("uid-w1", { role: "warden", staffId: "WARDEN01" })
      .firestore();
    const watchmanDb = testEnv
      .authenticatedContext("uid-g1", { role: "watchman", staffId: "GATE01" })
      .firestore();

    for (const db of [studentDb, wardenDb, watchmanDb]) {
      await assertFails(updateDoc(doc(db, "students", "22CS001"), { status: "Leave granted" }));
      await assertFails(setDoc(doc(db, "leaves", "leave3"), { secId: "22CS001" }));
      await assertFails(deleteDoc(doc(db, "devices", "dev1")));
      await assertFails(setDoc(doc(db, "gateLogs", "log2"), { secId: "22CS001" }));
      await assertFails(updateDoc(doc(db, "config", "gate"), { radiusMeters: 9999 }));
    }
  });

  it("allows watchman to read gateLogs and own staff profile, but not students or leaves", async () => {
    const db = testEnv
      .authenticatedContext("uid-g1", { role: "watchman", staffId: "GATE01" })
      .firestore();

    await assertSucceeds(getDocs(collection(db, "gateLogs")));
    await assertSucceeds(getDoc(doc(db, "config", "gate")));
    await assertSucceeds(getDoc(doc(db, "staff", "GATE01")));
    await assertFails(getDoc(doc(db, "staff", "WARDEN01")));
    await assertFails(getDocs(collection(db, "staff")));
    await assertFails(getDoc(doc(db, "students", "22CS001")));
    await assertFails(getDocs(collection(db, "students")));
    await assertFails(getDoc(doc(db, "leaves", "leave1")));
  });

  it("allows warden to read students, staff, leaves, devices, gateLogs, and config", async () => {
    const db = testEnv
      .authenticatedContext("uid-w1", { role: "warden", staffId: "WARDEN01" })
      .firestore();

    await assertSucceeds(getDocs(collection(db, "students")));
    await assertSucceeds(getDocs(collection(db, "staff")));
    await assertSucceeds(getDocs(collection(db, "leaves")));
    await assertSucceeds(getDocs(collection(db, "devices")));
    await assertSucceeds(getDocs(collection(db, "gateLogs")));
    await assertSucceeds(getDoc(doc(db, "config", "gate")));
    await assertFails(getDoc(doc(db, "gateQrTokens", "tok1")));
    await assertFails(getDoc(doc(db, "webauthnChallenges", "uid1")));
  });
});
