import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/services/api_client.dart';
import 'package:marketplace_app/utils/error_text.dart';

final _latin = RegExp(r'[A-Za-z]');

void main() {
  test('an Arabic server message passes through without the prefix', () {
    expect(errorText(Exception('الرصيد غير كافٍ')), 'الرصيد غير كافٍ');
  });

  test('a DRF list or field map keeps the sentence and drops the rest', () {
    expect(errorText(Exception('[هذا الحقل مطلوب.]')), 'هذا الحقل مطلوب.');
    expect(errorText(Exception('{price: [يجب أن يكون السعر أقل]}')),
        'يجب أن يكون السعر أقل');
  });

  test('network failures say so in Arabic', () {
    expect(errorText(const SocketException('Failed host lookup')), noConnectionText);
    expect(errorText(TimeoutException('after 0:00:30')), timeoutText);
    expect(errorText(const NoConnectionException()), 'لا يوجد اتصال بالإنترنت');
    expect(errorText(Exception('SocketException: Connection refused')), noConnectionText);
  });

  test('a garbled reply is not shown as Dart text', () {
    expect(errorText(const FormatException('Unexpected character')), badReplyText);
  });

  test('bare status codes get a sentence', () {
    expect(errorText(Exception('403')), 'غير مسموح بهذه العملية');
    expect(errorText(Exception('500')), 'خطأ في الخادم، حاول مجدداً');
  });

  test('a platform permission refusal is explained', () {
    final text = errorText(PlatformException(code: 'permission_denied', message: 'User denied'));
    expect(text, contains('الإذن'));
  });

  test('no English ever comes out', () {
    final cases = <Object>[
      Exception('Something odd happened'),
      StateError('Bad state: no element'),
      TypeError(),
      ArgumentError('value'),
      Exception('Request was throttled.'),
      Exception('Not found.'),
      'type \'Null\' is not a subtype of type \'String\'',
    ];
    for (final e in cases) {
      expect(errorText(e), isNot(matches(_latin)), reason: '$e');
    }
  });

  test('null and empty fall back', () {
    expect(errorText(null), genericErrorText);
    expect(errorText(Exception('')), genericErrorText);
    expect(errorText(Exception('x'), fallback: 'تعذّر الحفظ'), 'تعذّر الحفظ');
  });
}
