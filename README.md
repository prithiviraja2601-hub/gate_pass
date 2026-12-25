# Sairam Hostel Gate Pass

A two-site Flutter Web + Firebase system for Sairam College hostel gate pass management.

## Architecture

- **Student Portal** (`lib/main_student.dart`): Mobile-first web app for students. Shows leave status in words and colour, active leave details, device registration (WebCrypto + WebAuthn), and camera QR scanning for gate exit/entry. Students cannot request leave.
- **Warden & Watchman Portal** (`lib/main_warden.dart`):
  - **Warden** (`role: warden`): Live status dashboard (`Entered`, `Leave granted`, `On leave`, `Not entered`) with year filters, SEC ID search, single/1-day medical leave, one-tap festival leave with exclusions & confirmation, edit/cancel leave with audit history, late-return alerts & clearance, device reset, year promotion, and gate location/Wi-Fi IP settings.
  - **Watchman** (`role: watchman`): Full-screen server-signed QR rotating every 30 seconds and a live scan result feed (green/red). Cannot grant or change leave.
- **Backend** (`functions/src/`): TypeScript Cloud Functions v2 enforce all state transitions, `Asia/Kolkata` date rules, non-extractable WebCrypto device signatures, `@simplewebauthn/server` platform authenticator verification (`userVerification: required`), 30-second QR expiry, and campus Wi-Fi IP / GPS radius checks.
- **Firestore Rules** (`firestore.rules`): Students can read only their own `students`, `leaves`, and `devices` docs. All client writes are blocked; only Cloud Functions mutate state.

## UN SDG Palette

- Primary: `#19486A`
- Actions: `#00689D`
- Allowed (`Leave granted`): `#4C9F38`
- Warning (`On leave`): `#FD9D24`
- Blocked (`Not entered`): `#C5192D`
- Background: `#FFFFFF`

## Local Development (Firebase Emulator Suite)

1. Install Cloud Functions dependencies and build TypeScript:
   ```powershell
   npm --prefix functions install
   npm --prefix functions run build
   ```

2. Start the local Firebase emulators:
   ```powershell
   npx firebase-tools emulators:start --only auth,firestore,functions --project demo-project
   ```

3. Seed the local emulator from `seed/students.csv` (61 unique SEC IDs; `seed/` is gitignored and never uploaded or bundled):
   ```powershell
   npm --prefix functions run seed:emulator
   ```
   Local test passwords are generated into `seed/local-accounts.json` (gitignored).

4. Run the websites in Chrome against the local emulators:
   ```powershell
   flutter run -d chrome -t lib/main_student.dart
   flutter run -d chrome -t lib/main_warden.dart
   ```

5. In the Warden dashboard, click **Gate location** and add `127.0.0.1, ::1` (or your GPS coordinates) so local emulator scans pass the location check.

## Running Tests

- **Flutter analyzer & unit/widget tests**:
  ```powershell
  flutter analyze
  flutter test
  ```

- **Firestore security rule tests** (requires the Firestore emulator running on `127.0.0.1:8080`):
  ```powershell
  npm --prefix functions run test:rules
  ```
  > Note: `test:rules` clears the Firestore emulator before each test; re-run `npm --prefix functions run seed:emulator` afterward if you want the 61 seeded students back.

## Production Deployment Steps

> **Note:** Deploying to a live Firebase project requires `firebase login`, `flutterfire configure`, and a Blaze plan for Cloud Functions v2.

1. Authenticate and configure Firebase for your project:
   ```powershell
   firebase login
   flutterfire configure
   ```

2. Create two Firebase Hosting sites (e.g., `sairam-gate-student` and `sairam-gate-warden`) and map the targets in `.firebaserc`:
   ```powershell
   firebase target:apply hosting student <your-student-site-id>
   firebase target:apply hosting warden <your-warden-site-id>
   ```

3. Build TypeScript Cloud Functions and both Flutter Web apps (with `--dart-define=USE_EMULATOR=false`):
   ```powershell
   npm --prefix functions run build

   flutter build web -t lib/main_student.dart --dart-define=USE_EMULATOR=false
   Remove-Item -Recurse -Force build/student -ErrorAction SilentlyContinue
   Copy-Item -Recurse build/web build/student

   flutter build web -t lib/main_warden.dart --dart-define=USE_EMULATOR=false
   Remove-Item -Recurse -Force build/warden -ErrorAction SilentlyContinue
   Copy-Item -Recurse build/web build/warden
   ```

4. Deploy rules, functions, and both hosting sites:
   ```powershell
   firebase deploy --only firestore:rules,functions,hosting
   ```

5. Provision production staff/student accounts with Auth custom claims (`role`, `secId`/`staffId`) using Firebase Admin SDK, and configure `config/gate` (`campusWifiPublicIps`, `gateLatitude`, `gateLongitude`, `radiusMeters`) from the Warden portal.
