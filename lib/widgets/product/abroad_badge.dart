import 'package:flutter/material.dart';

import '../../models/product.dart';

/// شارة «✈ من الصين · 20–45 يوماً» فوق صورة المنتج.
///
/// على الصورة لا تحت الاسم: ارتفاع البطاقات ثابت، وسطر إضافي كان سيقصّ
/// السعر. والمدة جزء من الشارة لا تفصيلٌ في صفحة المنتج — من يرى «من
/// الصين» وحدها يفهم «أصلي»، لا «ينتظر شهراً».
class AbroadBadge extends StatelessWidget {
  final AbroadTerms terms;

  /// بلا البلد — للبطاقات الضيقة.
  final bool compact;

  const AbroadBadge({super.key, required this.terms, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final text = compact
        ? terms.daysRange
        : '${terms.fromCountry} · ${terms.daysRange}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xE6173A5E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.flight_rounded, size: 11, color: Colors.white),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
