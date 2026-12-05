import 'package:flutter/widgets.dart';

// اتجاه النص المختلط عربي/إنكليزي.
//
// التطبيق كله من اليمين (locale ar)، فكل فقرة تُبنى من اليمين. هذا صحيح
// للنص العربي، ويخطئ في ثلاث حالات يعالجها هذا الملف:
//
// 1. رقم هاتف داخل نص عربي: «+964 770 123 4567» يقلب مجموعاته ويرمي «+»
//    إلى الطرف الآخر ← [isolateLtr].
// 2. اسم أو عنوان كتبه المستخدم داخل جملة عربية («لإكمال حجز "Nike Air":»):
//    النقطتان وعلامتا التنصيص تقفز إلى الطرف الخطأ ← [isolate].
// 3. نص كتبه المستخدم كله بالإنكليزية (رسالة، تعليق، تقييم، وصف): يُحاذى
//    يميناً وتقفز نقطة النهاية إلى أوّله ← [textDirectionOf].

// علامات Unicode غير مرئية. تُبنى بأرقامها لا تُلصق كحروف: محرّر يُخفيها
// فيبدو السطر فارغاً، والمحلّل يحذّر منها في النص الحرفي.
final _lri = String.fromCharCode(0x2066); // Left-to-Right Isolate
final _rli = String.fromCharCode(0x2067); // Right-to-Left Isolate
final _pdi = String.fromCharCode(0x2069); // Pop Directional Isolate

/// يعزل [text] كجزء من اليسار إلى اليمين داخل نص عربي (LRI … PDI).
/// للهواتف والأكواد اللاتينية: الجزء يُقرأ من اليسار ولا يقلب ما حوله.
String isolateLtr(String text) => '$_lri$text$_pdi';

/// يعزل [text] باتجاهه هو حسب [titleDirectionOf]: من اليسار (LRI) إذا
/// خلا من أي حرف عربي، وإلا من اليمين (RLI).
/// لأسماء المستخدمين وعناوين المنتجات داخل جملة عربية، فيبقى ترتيب
/// الجملة سليماً أياً كانت لغة الاسم.
String isolate(String text) =>
    '${titleDirectionOf(text) == TextDirection.ltr ? _lri : _rli}$text$_pdi';

// حروف عربية/عبرية (مع الفارسية والكردية وأشكال العرض العربية). الأرقام
// العربية-الهندية (٠-٩ و۰-۹) ليست حروفاً قويّة فتُستثنى كباقي الأرقام.
bool _isRtlLetter(int c) =>
    ((c >= 0x0590 && c <= 0x08FF) &&
        !(c >= 0x0660 && c <= 0x0669) &&
        !(c >= 0x06F0 && c <= 0x06F9)) ||
    (c >= 0xFB1D && c <= 0xFDFF) ||
    (c >= 0xFE70 && c <= 0xFEFC);

// لاتيني (مع المشكَّل) ويوناني وسيريلي. × و÷ علامتان لا حرفان.
bool _isLtrLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x02AF && c != 0xD7 && c != 0xF7) ||
    (c >= 0x0370 && c <= 0x052F);

/// اتجاه نص كتبه المستخدم، من أوّل حرف قويّ فيه (قاعدة P2 في Unicode).
/// الأرقام والرموز والإيموجي لا تقرّر؛ نصّ بلا حروف يأخذ [fallback].
/// يُمرَّر إلى `Text.textDirection` فيُحاذى النص الإنكليزي يساراً وتبقى
/// نقطته في آخره.
TextDirection textDirectionOf(
  String text, {
  TextDirection fallback = TextDirection.rtl,
}) {
  for (final c in text.runes) {
    if (_isRtlLetter(c)) return TextDirection.rtl;
    if (_isLtrLetter(c)) return TextDirection.ltr;
  }
  return fallback;
}

/// اتجاه عنوان منتج أو اسم متجر أو مستخدم: من اليسار فقط إذا خلا من أي
/// حرف عربي. يُمرَّر إلى `Text.textDirection` للعناوين والأسماء.
///
/// يختلف عن [textDirectionOf] عمداً: البائع العربي يكتب الماركة أولاً
/// («iPhone 15 Pro مستعمل نظيف»). أوّل حرف قويّ يجعل السطر كله من اليسار،
/// فيبدأ القارئ من اليمين بـ«نظيف» ويقرأ الجملة مقلوبة. أما العنوان الخالي
/// من العربية («iPhone 15 Pro (256GB)») فمن اليسار، فيبقى القوس الأخير في
/// مكانه وتظهر النقاط «…» في آخره لا في أوّله.
TextDirection titleDirectionOf(String text) {
  for (final c in text.runes) {
    if (_isRtlLetter(c)) return TextDirection.rtl;
  }
  return TextDirection.ltr;
}
