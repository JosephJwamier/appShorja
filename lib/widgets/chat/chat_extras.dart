import 'package:flutter/material.dart';

import '../../models/chat.dart';
import '../../theme/app_colors.dart';
import '../../utils/amount_input.dart';
import '../../utils/formatters.dart';
import '../../utils/bidi.dart';
import '../text_controller_scope.dart';

/// ردود جاهزة: البائع يجيب الأسئلة المتكررة بضغطة، والمشتري يسألها.
const sellerQuickReplies = [
  'نعم، متوفر',
  'السعر نهائي',
  'التوصيل متاح لكل المحافظات',
  'يمكنك الحجز من صفحة المنتج مباشرة',
  'سأرد عليك بعد قليل',
];

const buyerQuickReplies = [
  'هل المنتج متوفر؟',
  'ما آخر سعر؟',
  'كم سعر التوصيل إلى محافظتي؟',
  'هل يوجد ضمان؟',
  'متى يصل الطلب؟',
];

Future<String?> showQuickRepliesSheet(BuildContext context,
    {required bool asSeller}) {
  final replies = asSeller ? sellerQuickReplies : buyerQuickReplies;
  return showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text('ردود سريعة',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
            ),
            for (final reply in replies)
              ListTile(
                leading: const Icon(Icons.bolt_outlined, color: AppColors.primary),
                title: Text(reply),
                onTap: () => Navigator.pop(ctx, reply),
              ),
          ],
        ),
      ),
    ),
  );
}

/// الاقتباس داخل فقاعة الردّ، أو فوق حقل الكتابة.
class ChatQuote extends StatelessWidget {
  final ChatReplyRef reply;
  final bool onPrimary;
  final String Function(ChatReplyRef) nameOf;
  final VoidCallback? onTap;

  const ChatQuote({
    super.key,
    required this.reply,
    required this.nameOf,
    this.onPrimary = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = onPrimary ? AppColors.onPrimary : AppColors.onSurface;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(
          color: (onPrimary ? Colors.white : AppColors.primary)
              .withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border(
            right: BorderSide(
                color: onPrimary ? Colors.white : AppColors.primary, width: 3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(nameOf(reply),
                style: TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.bold, color: fg)),
            const SizedBox(height: 2),
            Text(
              reply.preview,
              textDirection: textDirectionOf(reply.preview),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: fg.withValues(alpha: 0.85),
                fontStyle: reply.isDeleted ? FontStyle.italic : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// شريط «تردّ على» فوق حقل الكتابة، أو «تعدّل رسالة».
class ChatComposerBanner extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback onClose;

  const ChatComposerBanner({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      color: AppColors.surfaceContainer,
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primary)),
                Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.onSurfaceVariant)),
              ],
            ),
          ),
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// فاصل «رسائل جديدة» قبل أول رسالة لم تُقرأ عند الفتح.
class UnreadDivider extends StatelessWidget {
  const UnreadDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          const Expanded(child: Divider(color: AppColors.primary)),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text('رسائل جديدة',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary)),
          ),
          const Expanded(child: Divider(color: AppColors.primary)),
        ],
      ),
    );
  }
}

/// مدة العرض: «صالح لـ 5 ساعات» أو «انتهت مدته».
String? offerClockText(ChatMessage m) {
  final at = m.offerExpiresAt;
  if (at == null) return null;
  final left = at.difference(DateTime.now());
  if (left.isNegative) return 'انتهت مدة العرض';
  if (left.inHours >= 1) return 'صالح لـ ${left.inHours} ساعة';
  return 'صالح لـ ${left.inMinutes.clamp(1, 59)} دقيقة';
}

/// «آخر ظهور منذ ...» تحت اسم الطرف الآخر.
String lastSeenText(DateTime at) => 'آخر ظهور ${relativeTimeAr(at)}';

/// نافذة العرض المضاد: البائع يكتب سعره. تُرجع المبلغ أو null.
Future<double?> showCounterOfferDialog(BuildContext context,
    {required double buyerOffer}) {
  return showDialog<double>(
    context: context,
    builder: (ctx) => TextControllerScope(
      builder: (ctx, controller) {
        String? error;
        return StatefulBuilder(
          builder: (ctx, setState) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('عرض مضاد'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('عرض المشتري ${formatIqd(buyerOffer)}. اكتب السعر الذي تقبله:',
                      style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: const [AmountInputFormatter()],
                    decoration: InputDecoration(
                      suffixText: 'IQD',
                      errorText: error,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('تراجع'),
                ),
                FilledButton(
                  onPressed: () {
                    final value = parseAmount(controller.text);
                    if (value == null || value <= buyerOffer) {
                      setState(() => error =
                          'أعلى من عرض المشتري (${formatIqd(buyerOffer)})');
                      return;
                    }
                    Navigator.pop(ctx, value);
                  },
                  child: const Text('أرسل'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
