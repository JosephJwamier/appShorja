import 'package:flutter/material.dart';

import '../../models/product.dart';
import '../../theme/app_colors.dart';

String _d(DateTime d) => '${d.year}/${d.month}/${d.day}';

/// صندوق «يُشحن من الخارج» في صفحة المنتج: متى يصل، وما قواعد الإلغاء.
///
/// التاريخ محسوب من اليوم لا مدة مجرّدة: «20–45 يوماً» تُقرأ أقصر مما هي،
/// و«بين 22 كانون الأول و16 كانون الثاني» تُقرأ كما هي.
class AbroadTermsBox extends StatelessWidget {
  final AbroadTerms terms;

  const AbroadTermsBox({super.key, required this.terms});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final latest = terms.latestFrom(now);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF2FB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFBBD3EE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flight_rounded, size: 18, color: Color(0xFF173A5E)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'يُشحن ${terms.fromCountry} — طلب مسبق',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF173A5E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'يصلك تقريباً بين ${_d(terms.earliestFrom(now))} و${_d(latest)} '
            '(${terms.daysRange} من الدفع)',
            style: const TextStyle(fontSize: 13, color: AppColors.onSurface),
          ),
          const SizedBox(height: 8),
          ..._rules(latest).map(
            (r) => Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('•  ',
                      style: TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant)),
                  Expanded(
                    child: Text(r,
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// القواعد الثلاث كما يقرؤها المشتري. مهلة السماح (أسبوع) تكرارٌ لما في
/// الخادم (ABROAD_LATE_GRACE_DAYS) للعرض فقط؛ موعد الاسترداد الفعلي
/// لطلبٍ قائم يأتي من الخادم (AbroadOrder.refundFrom).
List<String> _rules(DateTime latest) => [
      'تلغي مجاناً وتسترد مالك كاملاً حتى يشحن البائع',
      'بعد أن يُشحن برقم تتبع لا يمكن الإلغاء',
      'إن لم يصلك حتى ${_d(latest.add(const Duration(days: 7)))} تستطيع إلغاءه '
          'واسترداد مالك كاملاً',
      'مالك محجوز عندنا، ولا يصل البائع إلا بعد استلامك',
    ];

/// يطلب موافقة المشتري الصريحة على مدة الشحن قبل الحجز. true = وافق.
///
/// مربّع يُؤشَّر لا زرّ «موافق» وحده: الخادم يحفظ وقت الموافقة دليلاً في أي
/// نزاع، والمربّع هو ما يجعل الموافقة قراءةً لا ضغطةً عابرة.
Future<bool> confirmAbroadTerms(BuildContext context, AbroadTerms terms) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _AbroadConsentDialog(terms: terms),
  );
  return ok == true;
}

class _AbroadConsentDialog extends StatefulWidget {
  final AbroadTerms terms;

  const _AbroadConsentDialog({required this.terms});

  @override
  State<_AbroadConsentDialog> createState() => _AbroadConsentDialogState();
}

class _AbroadConsentDialogState extends State<_AbroadConsentDialog> {
  bool _agreed = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.terms;
    return AlertDialog(
      title: const Text('هذا طلب مسبق'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AbroadTermsBox(terms: t),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _agreed,
              onChanged: (v) => setState(() => _agreed = v ?? false),
              title: Text(
                'أعرف أن هذا طلب مسبق يُشحن ${t.fromCountry} ويصل خلال ${t.daysRange}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('تراجع'),
        ),
        FilledButton(
          onPressed: _agreed ? () => Navigator.pop(context, true) : null,
          child: const Text('أوافق وأحجز'),
        ),
      ],
    );
  }
}
