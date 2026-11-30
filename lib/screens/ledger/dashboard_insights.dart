import 'package:shared_preferences/shared_preferences.dart';

import '../../models/ledger.dart';
import '../../utils/formatters.dart';

/// النسبة بين رقمين، أو null حين لا أساس للمقارنة.
double? pctChange(double now, double before) {
  if (before <= 0) return null;
  return (now - before) / before * 100;
}

/// «▲ 25% عن أمس» — أو «أول بيعة اليوم» حين لا مبيعات أمس.
String compareLine(double now, double before, String against) {
  final pct = pctChange(now, before);
  if (pct == null) {
    return now > 0 ? 'لا مبيعات $against للمقارنة' : '';
  }
  if (pct.abs() < 1) return 'مثل $against';
  final arrow = pct > 0 ? '▲' : '▼';
  return '$arrow ${pct.abs().toStringAsFixed(0)}% عن $against';
}

/// نصّ تذكير مهذّب بالدين، يُرسل من واتساب البائع نفسه.
String debtReminderText({
  required String storeName,
  required String customerName,
  required double balance,
}) {
  final who = customerName.trim().isEmpty ? '' : ' ${customerName.trim()}';
  final from = storeName.trim().isEmpty ? '' : ' من ${storeName.trim()}';
  return 'السلام عليكم$who،\n'
      'تذكير لطيف$from: المتبقّي في حسابك لدينا ${formatIqd(balance)}.\n'
      'شكراً لتعاملك معنا 🌷';
}

/// رابط واتساب جاهز بالنص، أو null حين لا رقم للزبون.
Uri? whatsappUri(String phone, String text) {
  // toWhatsappDigits يُرجع «964» لرقم فارغ: الطول يُفحص على ما كتبه البائع.
  if (phone.replaceAll(RegExp(r'[^0-9]'), '').length < 7) return null;
  final digits = toWhatsappDigits(phone);
  return Uri.parse('https://wa.me/$digits?text=${Uri.encodeComponent(text)}');
}

/// ملخص اليوم للمشاركة: يرسله البائع لشريكه أو يحفظه.
String dailySummaryText({
  required String storeName,
  required TodayGlance today,
  required DateTime day,
  double receivables = 0,
}) {
  final lines = <String>[
    'ملخص ${formatDateAr(day)}${storeName.trim().isEmpty ? '' : ' — ${storeName.trim()}'}',
    'المبيعات: ${formatIqd(today.revenue)} (${today.salesCount} بيعة)',
    if (today.salesApp > 0) 'منها عبر التطبيق: ${formatIqd(today.salesApp)}',
    'المصاريف: ${formatIqd(today.expenses)}',
    'في الدرج نقداً: ${formatIqd(today.drawer)}',
    if (receivables > 0) 'ديون لك عند الزبائن: ${formatIqd(receivables)}',
  ];
  final vs = compareLine(today.revenue, today.yesterdayRevenue, 'أمس');
  if (vs.isNotEmpty) lines.add(vs);
  return lines.join('\n');
}

/// هدف المبيعات اليومي: رقم يضعه البائع لنفسه، محفوظ على الجهاز.
class SalesGoal {
  static const _key = 'ledger_daily_sales_goal';

  static Future<double?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getDouble(_key);
      return (v == null || v <= 0) ? null : v;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(double? goal) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (goal == null || goal <= 0) {
        await prefs.remove(_key);
      } else {
        await prefs.setDouble(_key, goal);
      }
    } catch (_) {}
  }
}

/// كم من الهدف تحقّق، بين 0 و1.
double goalProgress(double revenue, double? goal) {
  if (goal == null || goal <= 0) return 0;
  return (revenue / goal).clamp(0.0, 1.0);
}
