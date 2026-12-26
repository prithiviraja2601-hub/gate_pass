import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'firebase_setup.dart';

/// Base URL of the Vercel Serverless API used when not running local emulators.
const String kApiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://gatepass-eight-taupe.vercel.app',
);

class BackendException implements Exception {
  BackendException(this.message);
  final String message;

  @override
  String toString() => message;
}

class BackendClient {
  BackendClient({
    FirebaseFunctions? functions,
    FirebaseAuth? auth,
    http.Client? httpClient,
  })  : _functions = functions ?? FirebaseFunctions.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _http = httpClient ?? http.Client();

  final FirebaseFunctions _functions;
  final FirebaseAuth _auth;
  final http.Client _http;

  Future<Map<String, dynamic>> call(
    String action,
    Map<String, dynamic> data,
  ) async {
    if (!kReleaseMode && kUseFirebaseEmulator) {
      try {
        final callable = _functions.httpsCallable(action);
        final res = await callable.call<dynamic>(data);
        final raw = res.data;
        if (raw is Map) {
          return Map<String, dynamic>.from(raw);
        }
        return const <String, dynamic>{};
      } on FirebaseFunctionsException catch (e) {
        throw BackendException(e.message ?? 'Action failed (${e.code}).');
      }
    }

    final user = _auth.currentUser;
    if (user == null) {
      throw BackendException('Sign in first.');
    }
    final idToken = await user.getIdToken();
    if (idToken == null || idToken.isEmpty) {
      throw BackendException('Could not read sign-in token.');
    }

    final uri = Uri.parse('$kApiBaseUrl/api/gatepass');
    final response = await _http.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $idToken',
      },
      body: jsonEncode({'action': action, 'data': data}),
    );

    final decoded = response.body.isNotEmpty
        ? jsonDecode(response.body)
        : const <String, dynamic>{};
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded is Map && decoded['result'] is Map) {
        return Map<String, dynamic>.from(decoded['result'] as Map);
      }
      return const <String, dynamic>{};
    }

    final message = (decoded is Map && decoded['message'] is String)
        ? decoded['message'] as String
        : 'Server error (${response.statusCode}).';
    throw BackendException(message);
  }
}
