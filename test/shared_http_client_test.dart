import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:marketplace_app/services/api_client.dart';
import 'package:marketplace_app/services/ledger_service.dart';

void main() {
  final seen = <Uri>[];

  setUp(() {
    seen.clear();
    ApiClient.instance.configure(
      getAccessToken: () => 'token',
      getRefreshToken: () => null,
      onTokensRefreshed: (_, _) {},
      onSessionExpired: () async {},
    );
    ApiClient.instance.httpClient = MockClient((r) async {
      seen.add(r.url);
      return http.Response('{"results": [], "next": null}', 200);
    });
  });

  test('every request goes through the one shared client', () async {
    await ApiClient.instance.get('/a/');
    await ApiClient.instance.post('/b/', body: {'x': 1});
    await ApiClient.instance.delete('/c/');
    expect(seen.map((u) => u.path.split('/').where((p) => p.isNotEmpty).last),
        ['a', 'b', 'c']);
  });

  test('the voided filter asks the server for voided entries only', () async {
    await LedgerService().fetchEntries(voidOnly: true);
    final q = seen.single.queryParameters;
    expect(q['void_only'], '1');
    // An older server that ignores void_only still sends the voided ones.
    expect(q['include_void'], '1');
  });

  test('the other filters do not ask for voided entries', () async {
    await LedgerService().fetchEntries();
    final q = seen.single.queryParameters;
    expect(q.containsKey('void_only'), isFalse);
    expect(q.containsKey('include_void'), isFalse);
  });
}
