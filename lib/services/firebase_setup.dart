import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';

/// Emulators stay on unless a build opts out with
/// `--dart-define=USE_EMULATOR=false`.
const bool kUseFirebaseEmulator = bool.fromEnvironment(
  'USE_EMULATOR',
  defaultValue: false,
);
const String kEmulatorHost = 'localhost';

bool _emulatorsConnected = false;

Future<void> initFirebase() async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  }
  if (kReleaseMode || !kUseFirebaseEmulator || _emulatorsConnected) return;

  await FirebaseAuth.instance.useAuthEmulator(kEmulatorHost, 9099);
  FirebaseFirestore.instance.useFirestoreEmulator(kEmulatorHost, 8080);
  FirebaseFunctions.instance.useFunctionsEmulator(kEmulatorHost, 5001);
  _emulatorsConnected = true;
}

/// Shown on the sign-in screen so a local build is obvious.
String get backendLabel => kUseFirebaseEmulator
    ? 'Local Firebase emulators'
    : (kReleaseMode ? 'Sairam' : 'Firebase project');
