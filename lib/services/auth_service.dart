import 'package:firebase_auth/firebase_auth.dart';

import '../models/session_user.dart';
import 'login_id.dart';

class AuthFailure implements Exception {
  AuthFailure(this.message);
  final String message;
}

class AuthService {
  AuthService({FirebaseAuth? auth}) : _auth = auth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  Stream<SessionUser?> get sessions {
    return _auth.authStateChanges().asyncMap(_sessionFor);
  }

  Future<SessionUser?> _sessionFor(User? user) async {
    if (user == null) return null;
    final token = await user.getIdTokenResult();
    final role = token.claims?['role'];
    if (role is! String) return null;
    final claimId = _claimId(token.claims, role);
    if (claimId == null || claimId.isEmpty) return null;
    return SessionUser(
      uid: user.uid,
      role: role,
      loginId: claimId,
      displayName: user.displayName ?? claimId,
    );
  }

  Future<void> signIn({
    required bool studentSite,
    required String id,
    required String password,
  }) async {
    if (password.isEmpty) {
      throw AuthFailure('Enter your password.');
    }

    final String email;
    final String normalized;
    try {
      normalized = normalizeLoginId(id);
      email = emailForLoginId(normalized);
    } on LoginIdException catch (error) {
      throw AuthFailure(error.message);
    }

    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        throw AuthFailure('Sign-in did not return an account.');
      }
      final token = await user.getIdTokenResult(true);
      final role = token.claims?['role'];
      if (role is! String) {
        await _auth.signOut();
        throw AuthFailure('This account has no role yet. Seed the local emulator and try again.');
      }
      if (studentSite && role != 'student') {
        await _auth.signOut();
        throw AuthFailure('This website is for students. Sign in with your SEC ID.');
      }
      if (!studentSite && role != 'warden' && role != 'watchman') {
        await _auth.signOut();
        throw AuthFailure('This website is for the warden and the gate watchman.');
      }
      final claimId = _claimId(token.claims, role);
      if (claimId == null || claimId.toUpperCase() != normalized) {
        await _auth.signOut();
        throw AuthFailure('This account is not linked to that ID.');
      }
    } on AuthFailure {
      rethrow;
    } on FirebaseAuthException catch (error) {
      throw AuthFailure(_messageFor(error.code));
    }
  }

  Future<void> signOut() => _auth.signOut();

  String? _claimId(Map<String, dynamic>? claims, String role) {
    if (claims == null) return null;
    final value = role == 'student' ? claims['secId'] : claims['staffId'];
    if (value is! String) return null;
    return value;
  }

  String _messageFor(String code) {
    return switch (code) {
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' ||
      'invalid-email' =>
        'That ID and password do not match.',
      'network-request-failed' =>
        'Cannot reach the local Firebase emulators. Start them, then try again.',
      'too-many-requests' => 'Too many attempts. Wait a moment and try again.',
      'user-disabled' => 'This account is disabled.',
      _ => 'Sign-in failed ($code).',
    };
  }
}
