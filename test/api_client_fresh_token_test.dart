import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/services/api_client.dart';

/// A JWT-shaped string whose payload carries [exp]; the signature is not
/// checked by the app (the server does that), so any third part will do.
String _jwt(DateTime exp) {
  String part(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.'
      '${part({'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

void main() {
  test('a token with time left is returned as it is, with no refresh', () async {
    final token = _jwt(DateTime.now().add(const Duration(minutes: 20)));
    var expired = false;
    ApiClient.instance.configure(
      getAccessToken: () => token,
      getRefreshToken: () => null,
      onTokensRefreshed: (_, _) {},
      onSessionExpired: () async => expired = true,
    );
    expect(await ApiClient.instance.freshAccessToken(), token);
    expect(expired, isFalse);
  });

  test('an expiring token with nothing to refresh it ends the session', () async {
    final token = _jwt(DateTime.now().add(const Duration(seconds: 10)));
    var expired = false;
    ApiClient.instance.configure(
      getAccessToken: () => token,
      getRefreshToken: () => null,
      onTokensRefreshed: (_, _) {},
      onSessionExpired: () async => expired = true,
    );
    expect(await ApiClient.instance.freshAccessToken(), isNull);
    expect(expired, isTrue);
  });

  test('no sign-in, no token', () async {
    ApiClient.instance.configure(
      getAccessToken: () => null,
      getRefreshToken: () => null,
      onTokensRefreshed: (_, _) {},
      onSessionExpired: () async {},
    );
    expect(await ApiClient.instance.freshAccessToken(), isNull);
  });
}
