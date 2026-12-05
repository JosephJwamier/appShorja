import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/reservation.dart';
import 'package:marketplace_app/utils/order_merge.dart';

Map<String, dynamic> _user(int id) => {'id': id, 'username': 'u$id'};

Reservation _r(int id, {String? key, bool separately = false, String status = 'completed'}) =>
    Reservation.fromJson({
      'id': id,
      'item': {
        'id': 100 + id,
        'title': 'منتج $id',
        'description': 'd',
        'owner': _user(1),
        'images': const [],
      },
      'buyer': _user(2),
      'quantity': 1,
      'deposit_amount': '10000.00',
      'total_price': '100000.00',
      'status': status,
      'reserved_at': '2026-12-05T10:00:00Z',
      'expires_at': '2026-12-06T10:00:00Z',
      'time_remaining': 0,
      'can_cancel': false,
      'can_approve': false,
      'buyer_approved': false,
      'merge_key': key,
      'ship_separately': separately,
    });

List<List<int>> _ids(List<List<Reservation>> groups) =>
    [for (final g in groups) [for (final r in g) r.id]];

void main() {
  test('the server fields are read', () {
    final r = _r(1, key: '1-2-3-4', separately: true);
    expect(r.mergeKey, '1-2-3-4');
    expect(r.shipSeparately, isTrue);
    // An older server sends neither.
    final old = Reservation.fromJson(_rJson());
    expect(old.mergeKey, isNull);
    expect(old.shipSeparately, isFalse);
  });

  test('orders with one key become one card, where the newest one stood', () {
    final list = [
      _r(5, key: 'a'),
      _r(4, status: 'pending'),
      _r(3, key: 'b'),
      _r(2, key: 'a'),
      _r(1, key: 'b'),
    ];
    expect(_ids(mergeForDelivery(list)), [
      [5, 2],
      [4],
      [3, 1],
    ]);
  });

  test('a lone order with a key is still an ordinary card', () {
    expect(_ids(mergeForDelivery([_r(1, key: 'a'), _r(2)])), [
      [1],
      [2],
    ]);
  });

  test('an order the seller split off stands alone', () {
    final list = [_r(3, key: 'a'), _r(2, key: 'a', separately: true), _r(1, key: 'a')];
    expect(_ids(mergeForDelivery(list)), [
      [3, 1],
      [2],
    ]);
  });

  test('what leaves along with an order is what the server will send', () {
    final a = _r(3, key: 'a');
    final split = _r(2, key: 'a', separately: true);
    final b = _r(1, key: 'a');
    final other = _r(0, key: 'z');
    final all = [a, split, b, other];

    expect(mergeSiblings(a, all).map((r) => r.id), [1]);
    // Split off: it leaves alone.
    expect(mergeSiblings(split, all), isEmpty);
    // No key: nothing waits for a trip with it.
    expect(mergeSiblings(_r(9), all), isEmpty);
  });

  test('put back is offered only while there is something to rejoin', () {
    final split = _r(2, key: 'a', separately: true);
    expect(canRejoin(split, [split, _r(1, key: 'a')]), isTrue);
    expect(canRejoin(split, [split, _r(1, key: 'b')]), isFalse);
    expect(canRejoin(_r(1, key: 'a'), [_r(1, key: 'a'), _r(3, key: 'a')]), isFalse,
        reason: 'not split off — it is already merged');
  });
}

Map<String, dynamic> _rJson() => {
      'id': 1,
      'item': {
        'id': 1,
        'title': 't',
        'description': 'd',
        'owner': _user(1),
        'images': const [],
      },
      'buyer': _user(2),
      'quantity': 1,
      'deposit_amount': '0',
      'total_price': '0',
      'status': 'pending',
      'reserved_at': '2026-12-05T10:00:00Z',
      'expires_at': '2026-12-06T10:00:00Z',
      'time_remaining': 0,
      'can_cancel': false,
      'can_approve': false,
      'buyer_approved': false,
    };
