import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../services/api_client.dart';

/// What the user reads when something fails.
///
/// Screens used to show `e.toString()` with the "Exception: " cut off, so
/// whatever the error carried reached the screen as it was: a server reply
/// (Arabic since the API speaks Arabic), but also Dart's own text —
/// "SocketException: Failed host lookup", "FormatException: Unexpected
/// character", "type 'Null' is not a subtype of type 'String'", a bare "403".
///
/// The rule here: Arabic passes through, cleaned of list brackets and field
/// names; a failure we recognise gets its own Arabic sentence; anything else
/// in English becomes [fallback]. English never reaches the screen.
String errorText(Object? e, {String fallback = genericErrorText}) {
  if (e == null) return fallback;
  if (e is NoConnectionException || e is SessionExpiredException) {
    return e.toString();
  }
  if (e is SocketException ||
      e is HttpException ||
      e is HandshakeException ||
      e is http.ClientException) {
    return noConnectionText;
  }
  if (e is TimeoutException) return timeoutText;
  if (e is FormatException) return badReplyText;
  if (e is PlatformException) {
    final m = e.message ?? '';
    if (_arabic.hasMatch(m)) return _clean(m);
    return _known(('${e.code} $m').toLowerCase()) ?? fallback;
  }

  final text = _clean(_stripPrefix(e.toString()));
  if (text.isEmpty) return fallback;
  if (_arabic.hasMatch(text)) return text;
  return _statusText[text] ?? _known(text.toLowerCase()) ?? fallback;
}

const genericErrorText = 'حدث خطأ، حاول مرة أخرى';
const noConnectionText = 'لا يوجد اتصال بالإنترنت';
const timeoutText = 'انتهت مهلة الاتصال، حاول مرة أخرى';
const badReplyText = 'وصل رد غير متوقع من الخادم، حاول مرة أخرى';

final _arabic = RegExp(r'[؀-ۿ]');

const _statusText = {
  '400': 'تعذّر تنفيذ الطلب، تحقّق من البيانات',
  '401': 'سجّل الدخول أولاً',
  '403': 'غير مسموح بهذه العملية',
  '404': 'لم يُعثر على المطلوب',
  '409': 'تغيّر هذا للتو، حدّث الصفحة وحاول مرة أخرى',
  '413': 'الملف كبير جداً',
  '429': 'محاولات كثيرة، انتظر قليلاً ثم حاول مرة أخرى',
  '500': 'خطأ في الخادم، حاول مجدداً',
  '502': 'الخادم غير متاح الآن، حاول بعد قليل',
  '503': 'الخادم غير متاح الآن، حاول بعد قليل',
  '504': 'الخادم غير متاح الآن، حاول بعد قليل',
};

/// English failures that have a meaning the user can act on.
String? _known(String lower) {
  bool has(List<String> words) => words.any(lower.contains);
  if (has(['socketexception', 'failed host lookup', 'connection refused',
      'network is unreachable', 'connection closed', 'connection reset',
      'no address associated', 'clientexception', 'handshake'])) {
    return noConnectionText;
  }
  if (has(['timeout', 'timed out'])) return timeoutText;
  if (has(['formatexception', 'unexpected character', 'unexpected end of input'])) {
    return badReplyText;
  }
  if (has(['permission', 'denied'])) return 'لم يُمنح الإذن المطلوب، فعّله من إعدادات الهاتف';
  if (has(['location service', 'location services'])) return 'خدمة الموقع مغلقة، فعّلها من إعدادات الهاتف';
  if (has(['camera'])) return 'تعذّر فتح الكاميرا';
  if (has(['throttled', 'too many'])) return _statusText['429'];
  if (has(['insufficient balance'])) return 'الرصيد غير كافٍ';
  if (has(['insufficient stock', 'out of stock'])) return 'الكمية غير كافية';
  if (has(['not found'])) return _statusText['404'];
  if (has(['server error'])) return _statusText['500'];
  return null;
}

String _stripPrefix(String s) {
  var t = s.trim();
  for (final p in const ['Exception: ', 'Exception:', 'Bad state: ', 'StateError: ']) {
    if (t.startsWith(p)) t = t.substring(p.length).trim();
  }
  return t;
}

/// A DRF reply turned into a string reads `[هذا الحقل مطلوب.]` or
/// `{price: [يجب أن يكون السعر …]}`: keep the sentences, drop the brackets
/// and the English field names.
String _clean(String s) {
  var t = s.trim();
  if (!_arabic.hasMatch(t)) return t;
  t = t
      .replaceAll(RegExp(r'\b[a-z_]+\s*:\s*'), '')
      .replaceAll(RegExp(r'[\[\]{}]'), '')
      .replaceAll(RegExp(r'ErrorDetail\(string=|, code=[a-z_]+\)'), '')
      .replaceAll(RegExp(r"^'|'$"), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  if (t.endsWith(',')) t = t.substring(0, t.length - 1).trim();
  return t;
}
