import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/reservation.dart';
import '../../theme/app_colors.dart';

String _day(DateTime d) => '${d.year}/${d.month}/${d.day}';

/// رحلة طلبٍ من الخارج في صفحة الطلب: خطّ زمني بخمس محطّات، ورقم التتبع،
/// وما على كل طرف الآن.
///
/// كل ما فيها من الخادم (AbroadOrder): المرحلة، والمواعيد، ومتى يُفتح
/// الاسترداد. الشاشة ترسم ولا تحسب — حسابٌ ثانٍ هنا كان سيختلف مع
/// الخادم في يوم الحدّ بالضبط، وهو اليوم الذي يهمّ.
class AbroadOrderCard extends StatelessWidget {
  final AbroadOrder order;
  final bool isBuyer;
  final bool isSeller;

  /// الحجز مدفوع وقائم (status == completed).
  final bool isOpen;
  final DateTime? paidAt;
  final DateTime? receivedAt;
  final VoidCallback? onMarkShipped;
  final VoidCallback? onMarkArrived;

  const AbroadOrderCard({
    super.key,
    required this.order,
    required this.isBuyer,
    required this.isSeller,
    required this.isOpen,
    this.paidAt,
    this.receivedAt,
    this.onMarkShipped,
    this.onMarkArrived,
  });

  static const _order = [
    'awaiting_shipment',
    'shipped',
    'arrived',
    'with_courier',
    'received',
  ];

  int get _reached {
    final i = _order.indexOf(order.stage);
    return i < 0 ? -1 : i;
  }

  @override
  Widget build(BuildContext context) {
    final steps = <(String, String?, IconData)>[
      ('تم الدفع', paidAt != null ? _day(paidAt!) : null, Icons.payments_outlined),
      (
        'شُحن من ${order.fromCountry}',
        order.shippedAt != null ? _day(order.shippedAt!) : null,
        Icons.flight_takeoff_rounded,
      ),
      (
        'وصل العراق',
        order.arrivedAt != null
            ? _day(order.arrivedAt!)
            : (order.expectedFrom != null && order.expectedTo != null
                ? 'متوقع ${_day(order.expectedFrom!)} – ${_day(order.expectedTo!)}'
                : null),
        Icons.flight_land_rounded,
      ),
      ('مع شركة التوصيل', null, Icons.local_shipping_outlined),
      ('استلمته', receivedAt != null ? _day(receivedAt!) : null, Icons.verified_outlined),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceContainer),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flight_rounded, size: 15, color: AppColors.primary),
              const SizedBox(width: 6),
              Text(
                'طلب مسبق — يُشحن من ${order.fromCountry}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_reached >= 0)
            for (var i = 0; i < steps.length; i++)
              _Step(
                title: steps[i].$1,
                detail: steps[i].$2,
                icon: steps[i].$3,
                // «تم الدفع» محطة 0، والمرحلة awaiting_shipment تعني أنها
                // تمّت وحدها؛ فالمحطة i تمّت إذا بلغ الطلب المرحلة i.
                done: i <= _reached,
                isLast: i == steps.length - 1,
              )
          else
            Text(
              _endedText(order.stage),
              style: const TextStyle(fontSize: 13, color: AppColors.onSurfaceVariant),
            ),
          if (order.trackingNumber != null) ...[
            const SizedBox(height: 10),
            _TrackingRow(number: order.trackingNumber!, carrier: order.carrier),
          ],
          ..._notes(),
          if (isSeller && isOpen) ..._sellerButtons(),
        ],
      ),
    );
  }

  String _endedText(String stage) => switch (stage) {
        'not_paid' => order.expectedTo != null
            ? 'يصل تقريباً بين ${_day(order.expectedFrom!)} و${_day(order.expectedTo!)} إن دُفع اليوم'
            : 'لم يُدفع بعد',
        'cancelled' => 'أُلغي الطلب',
        'refunded' => 'رُدّ المبلغ للمشتري',
        'expired' => 'انتهت مهلة الحجز',
        _ => '',
      };

  List<Widget> _notes() {
    if (!isOpen) return const [];
    final notes = <(String, Color)>[];
    final late = order.isLate;
    if (isBuyer) {
      if (order.stage == 'awaiting_shipment') {
        notes.add((
          'تستطيع إلغاء الطلب واسترداد مالك كاملاً حتى يشحنه البائع.',
          AppColors.onSurfaceVariant,
        ));
      } else if (late) {
        notes.add((
          'تأخّر الطلب عن وعد البائع. تستطيع إلغاءه الآن واسترداد مالك كاملاً، أو انتظاره.',
          AppColors.error,
        ));
      } else if (order.refundFrom != null &&
          (order.stage == 'shipped' || order.stage == 'arrived')) {
        notes.add((
          'إن لم يصلك حتى ${_day(order.refundFrom!)} تستطيع إلغاءه واسترداد مالك كاملاً.',
          AppColors.onSurfaceVariant,
        ));
      }
    }
    if (isSeller) {
      if (order.stage == 'awaiting_shipment' && order.shipBy != null) {
        notes.add((
          'سجّل الشحن مع رقم التتبع حال شحنه (يُتوقَّع قبل ${_day(order.shipBy!)}). '
              'قبل ذلك يستطيع المشتري الإلغاء.',
          AppColors.onSurfaceVariant,
        ));
      } else if (late) {
        notes.add((
          'تجاوز الطلب المدة التي وعدت بها، وصار المشتري يستطيع إلغاءه واسترداد ماله.',
          AppColors.error,
        ));
      } else if (order.stage == 'arrived') {
        notes.add((
          'وصل الطلب العراق — أرسله الآن مع شركة التوصيل أو سلّمه يداً بيد.',
          AppColors.onSurfaceVariant,
        ));
      }
    }
    return [
      for (final (text, color) in notes) ...[
        const SizedBox(height: 10),
        Text(text, style: TextStyle(fontSize: 12.5, color: color, height: 1.4)),
      ],
    ];
  }

  List<Widget> _sellerButtons() {
    final buttons = <Widget>[];
    if (order.canMarkShipped) {
      final first = order.shippedAt == null;
      buttons.add(first
          ? FilledButton.icon(
              onPressed: onMarkShipped,
              icon: const Icon(Icons.flight_takeoff_rounded, size: 18),
              label: const Text('تم الشحن — أدخل رقم التتبع'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                minimumSize: const Size.fromHeight(44),
              ),
            )
          : TextButton.icon(
              onPressed: onMarkShipped,
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('تصحيح رقم التتبع'),
            ));
    }
    if (order.canMarkArrived) {
      buttons.add(OutlinedButton.icon(
        onPressed: onMarkArrived,
        icon: const Icon(Icons.flight_land_rounded, size: 18),
        label: const Text('وصل العراق'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: const BorderSide(color: AppColors.primary),
          minimumSize: const Size.fromHeight(44),
        ),
      ));
    }
    return [
      for (final b in buttons) ...[const SizedBox(height: 10), b],
    ];
  }
}

class _Step extends StatelessWidget {
  final String title;
  final String? detail;
  final IconData icon;
  final bool done;
  final bool isLast;

  const _Step({
    required this.title,
    required this.detail,
    required this.icon,
    required this.done,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final color = done ? AppColors.success : AppColors.outlineVariant;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: done ? AppColors.success : AppColors.surfaceContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 14, color: done ? Colors.white : AppColors.outline),
              ),
              if (!isLast)
                Expanded(child: Container(width: 2, color: color)),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 14, top: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: done ? FontWeight.w700 : FontWeight.w500,
                      color: done ? AppColors.onSurface : AppColors.onSurfaceVariant,
                    ),
                  ),
                  if (detail != null)
                    Text(
                      detail!,
                      style: const TextStyle(
                          fontSize: 11.5, color: AppColors.onSurfaceVariant),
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

class _TrackingRow extends StatelessWidget {
  final String number;
  final String? carrier;

  const _TrackingRow({required this.number, this.carrier});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  carrier != null ? 'رقم التتبع ($carrier)' : 'رقم التتبع',
                  style: const TextStyle(fontSize: 11, color: AppColors.onSurfaceVariant),
                ),
                SelectableText(
                  number,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'نسخ',
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: number));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('نُسخ رقم التتبع')),
              );
            },
          ),
        ],
      ),
    );
  }
}
