/// Login IDs are SEC IDs or staff IDs. Auth stores them as emulator emails.
const loginEmailDomain = 'gatepass.local';

final _loginIdPattern = RegExp(r'^[A-Z0-9]{4,32}$');

class LoginIdException implements Exception {
  LoginIdException(this.message);
  final String message;
}

String normalizeLoginId(String raw) {
  final id = raw.trim().toUpperCase();
  if (!_loginIdPattern.hasMatch(id)) {
    throw LoginIdException('Use 4 to 32 letters or digits, with no spaces.');
  }
  return id;
}

String emailForLoginId(String raw) {
  return '${normalizeLoginId(raw).toLowerCase()}@$loginEmailDomain';
}
