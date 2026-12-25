// Browser security helper for Sairam Hostel Gate Pass:
// 1. Non-extractable ECDSA P-256 keypair stored in IndexedDB (1 SEC ID per device)
// 2. WebAuthn platform authenticator registration & assertion
// 3. Browser geolocation helper
(function () {
  const DB_NAME = "sairam_gate_security";
  const STORE_NAME = "device_keys";
  const KEY_RECORD_ID = "primary";

  function openDb() {
    return new Promise((resolve, reject) => {
      const req = indexedDB.open(DB_NAME, 1);
      req.onupgradeneeded = () => {
        const db = req.result;
        if (!db.objectStoreNames.contains(STORE_NAME)) {
          db.createObjectStore(STORE_NAME, { keyPath: "id" });
        }
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error || new Error("IndexedDB unavailable"));
    });
  }

  async function readRecord() {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(STORE_NAME, "readonly");
      const req = tx.objectStore(STORE_NAME).get(KEY_RECORD_ID);
      req.onsuccess = () => resolve(req.result || null);
      req.onerror = () => reject(req.error);
    });
  }

  async function writeRecord(record) {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(STORE_NAME, "readwrite");
      const req = tx.objectStore(STORE_NAME).put({ id: KEY_RECORD_ID, ...record });
      req.onsuccess = () => resolve(true);
      req.onerror = () => reject(req.error);
    });
  }

  async function clearRecord() {
    const db = await openDb();
    return new Promise((resolve, reject) => {
      const tx = db.transaction(STORE_NAME, "readwrite");
      const req = tx.objectStore(STORE_NAME).delete(KEY_RECORD_ID);
      req.onsuccess = () => resolve(true);
      req.onerror = () => reject(req.error);
    });
  }

  function bufToBase64(buffer) {
    const bytes = new Uint8Array(buffer);
    let binary = "";
    for (let i = 0; i < bytes.length; i++) {
      binary += String.fromCharCode(bytes[i]);
    }
    return btoa(binary);
  }

  function bufToBase64Url(buffer) {
    return bufToBase64(buffer)
      .replace(/\+/g, "-")
      .replace(/\//g, "_")
      .replace(/=+$/g, "");
  }

  function base64UrlToBuf(str) {
    const pad = str.length % 4 === 0 ? "" : "=".repeat(4 - (str.length % 4));
    const b64 = str.replace(/-/g, "+").replace(/_/g, "/") + pad;
    const binary = atob(b64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) {
      bytes[i] = binary.charCodeAt(i);
    }
    return bytes.buffer;
  }

  async function ensureDeviceKey(secId, forceReset) {
    const existing = await readRecord();
    if (existing && !forceReset) {
      if (existing.boundSecId && existing.boundSecId !== secId) {
        throw new Error(
          `This device is already bound to ${existing.boundSecId}. Only one SEC ID is allowed per device.`
        );
      }
      return {
        deviceId: existing.deviceId,
        publicKeySpkiBase64: existing.publicKeySpkiBase64,
        boundSecId: existing.boundSecId || null,
      };
    }

    // Generate a non-extractable ECDSA P-256 keypair in WebCrypto.
    const keyPair = await crypto.subtle.generateKey(
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["sign", "verify"]
    );
    const spki = await crypto.subtle.exportKey("spki", keyPair.publicKey);
    const digest = await crypto.subtle.digest("SHA-256", spki);
    const deviceId = bufToBase64Url(digest);
    const publicKeySpkiBase64 = bufToBase64(spki);

    await writeRecord({
      deviceId,
      publicKeySpkiBase64,
      privateKey: keyPair.privateKey,
      boundSecId: secId,
    });

    return { deviceId, publicKeySpkiBase64, boundSecId: secId };
  }

  async function getDeviceState() {
    const rec = await readRecord();
    if (!rec) return null;
    return JSON.stringify({
      deviceId: rec.deviceId,
      boundSecId: rec.boundSecId || null,
    });
  }

  async function signPayload(payload) {
    const rec = await readRecord();
    if (!rec || !rec.privateKey) {
      throw new Error("No registered device key found in this browser.");
    }
    const encoded = new TextEncoder().encode(payload);
    const sig = await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      rec.privateKey,
      encoded
    );
    return bufToBase64(sig);
  }

  async function createWebAuthnCredential(optionsJson) {
    const opts = JSON.parse(optionsJson);
    const publicKey = {
      ...opts,
      challenge: base64UrlToBuf(opts.challenge),
      user: {
        ...opts.user,
        id: base64UrlToBuf(opts.user.id),
      },
      excludeCredentials: (opts.excludeCredentials || []).map((c) => ({
        ...c,
        id: base64UrlToBuf(c.id),
      })),
    };
    const cred = await navigator.credentials.create({ publicKey });
    if (!cred) {
      throw new Error("Platform authenticator registration was cancelled.");
    }
    const resp = cred.response;
    return JSON.stringify({
      id: cred.id,
      rawId: bufToBase64Url(cred.rawId),
      type: cred.type,
      clientExtensionResults: cred.getClientExtensionResults(),
      authenticatorAttachment: cred.authenticatorAttachment,
      response: {
        attestationObject: bufToBase64Url(resp.attestationObject),
        clientDataJSON: bufToBase64Url(resp.clientDataJSON),
        transports: resp.getTransports ? resp.getTransports() : [],
      },
    });
  }

  async function getWebAuthnAssertion(optionsJson) {
    const opts = JSON.parse(optionsJson);
    const publicKey = {
      ...opts,
      challenge: base64UrlToBuf(opts.challenge),
      allowCredentials: (opts.allowCredentials || []).map((c) => ({
        ...c,
        id: base64UrlToBuf(c.id),
      })),
    };
    const cred = await navigator.credentials.get({ publicKey });
    if (!cred) {
      throw new Error("Biometric/PIN verification was cancelled.");
    }
    const resp = cred.response;
    return JSON.stringify({
      id: cred.id,
      rawId: bufToBase64Url(cred.rawId),
      type: cred.type,
      clientExtensionResults: cred.getClientExtensionResults(),
      authenticatorAttachment: cred.authenticatorAttachment,
      response: {
        authenticatorData: bufToBase64Url(resp.authenticatorData),
        clientDataJSON: bufToBase64Url(resp.clientDataJSON),
        signature: bufToBase64Url(resp.signature),
        userHandle: resp.userHandle ? bufToBase64Url(resp.userHandle) : null,
      },
    });
  }

  function getCurrentPosition() {
    return new Promise((resolve) => {
      if (!navigator.geolocation) {
        resolve(null);
        return;
      }
      navigator.geolocation.getCurrentPosition(
        (pos) =>
          resolve(
            JSON.stringify({
              latitude: pos.coords.latitude,
              longitude: pos.coords.longitude,
            })
          ),
        () => resolve(null),
        { enableHighAccuracy: true, timeout: 6000, maximumAge: 15000 }
      );
    });
  }

  window.sairamGateSecurity = {
    ensureDeviceKey: async (secId, forceReset) =>
      JSON.stringify(await ensureDeviceKey(secId, !!forceReset)),
    getDeviceState,
    clearDeviceKey: clearRecord,
    signPayload,
    createWebAuthnCredential,
    getWebAuthnAssertion,
    getCurrentPosition,
  };
})();
