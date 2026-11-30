class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The account/password step succeeded, but CAS requires a device or QR check.
class SecondaryVerificationRequired extends AuthException {
  const SecondaryVerificationRequired() : super('该账号需要完成学校设备验证，暂时无法登录。');
}
