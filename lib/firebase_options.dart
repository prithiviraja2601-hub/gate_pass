import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Local emulator options for project `demo-project` (see `.firebaserc`).
///
/// These values are public placeholders. They are not a service account and
/// they are not a production project. `flutterfire configure` replaces this
/// file when a real Firebase project is connected. Keep the emulator flag on
/// until deployment is explicitly requested.
class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    throw UnsupportedError(
      'Sairam Gate Pass runs as two Flutter web sites.',
    );
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyC-i7wsfnqM0Yirna__8QboPfIWr-06Gds',
    appId: '1:367654906553:web:2b73e71a08cd39a2600968',
    messagingSenderId: '367654906553',
    projectId: 'gatepass-2652c',
    authDomain: 'gatepass-2652c.firebaseapp.com',
    storageBucket: 'gatepass-2652c.firebasestorage.app',
    measurementId: 'G-JHZX953GLP',
  );
}
