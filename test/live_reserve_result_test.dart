import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/live_session.dart';
import 'package:marketplace_app/services/live_session_service.dart';

LiveReserveResult _parse(int status, Map<String, dynamic> body) =>
    LiveReserveResult.parse(status, jsonEncode(body));

void main() {
  group('LiveReserveResult', () {
    test('short of money carries what the top-up dialog shows', () {
      final r = _parse(400, {
        'success': false,
        'code': 'insufficient_balance',
        'required': '40000.00',
        'available': '5000.00',
        'missing': '35000.00',
        'message': 'رصيد محفظتك لا يكفي لهذا الحجز',
      });
      expect(r.success, isFalse);
      expect(r.isShortOfMoney, isTrue);
      expect(r.isShortOfStock, isFalse);
      expect((r.required, r.available, r.missing), (40000.0, 5000.0, 35000.0));
    });

    test('short of stock says what is left', () {
      final r = _parse(400, {
        'success': false,
        'code': 'not_enough_stock',
        'available_quantity': 2,
        'message': 'المتوفّر 2 فقط — قلّل الكمية',
      });
      expect(r.isShortOfStock, isTrue);
      expect(r.availableQuantity, 2);
      expect(r.message, contains('2'));
    });

    test('a coded error keeps its own message, not the raw field detail', () {
      // An older server put the wallet's raw text in `errors`.
      final r = _parse(400, {
        'success': false,
        'code': 'insufficient_balance',
        'message': 'رصيد محفظتك لا يكفي لهذا الحجز',
        'errors': 'الرصيد غير كافٍ. المتاح: 0، المطلوب: 20',
      });
      expect(r.message, 'رصيد محفظتك لا يكفي لهذا الحجز');
    });

    test('a validation failure explains itself by its fields', () {
      final r = _parse(400, {
        'success': false,
        'message': 'بيانات غير صالحة',
        'errors': {
          'delivery_location_id': ['عنوان التوصيل غير موجود'],
        },
      });
      expect(r.code, isNull);
      expect(r.message, 'عنوان التوصيل غير موجود');
    });

    test('success', () {
      final r = _parse(201, {'success': true, 'message': 'تم الحجز'});
      expect(r.success, isTrue);
      expect(r.isShortOfMoney || r.isShortOfStock, isFalse);
    });

    test('a body that is not JSON is a failure, not a crash', () {
      final r = LiveReserveResult.parse(502, '<html>Bad Gateway</html>');
      expect(r.success, isFalse);
      expect(r.message, isNotEmpty);
    });
  });

  group('LiveSessionItem.availableQuantity', () {
    Map<String, dynamic> entry([Object? available]) => {
          'id': 1,
          'item': {'id': 7, 'name': 'سماعات'},
          'price': '100.00',
          'deposit_amount': '20.00',
          'status': 'now_showing',
          'available_quantity': ?available,
        };

    test('read from the queue entry', () {
      expect(LiveSessionItem.fromJson(entry(3)).availableQuantity, 3);
    });

    test('unknown from an older server: no limit on the app side', () {
      expect(LiveSessionItem.fromJson(entry()).availableQuantity, isNull);
    });

    test('follows the live updates and keeps the rest', () {
      final item = LiveSessionItem.fromJson(entry(5));
      final after = item.copyWith(availableQuantity: 2);
      expect(after.availableQuantity, 2);
      expect(after.status, 'now_showing');
      expect(after.copyWith(status: 'sold_out').availableQuantity, 2);
    });
  });
}
