import 'package:flutter/material.dart';

import '../../services/live_session_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/formatters.dart';

/// ما حقّقه البث، يراه التاجر فور ضغطه «إنهاء»: مدّته ومن شاهد وما بيع ومن
/// تابع. كانت الشاشة تُغلق فلا يعرف التاجر هل كان بثّه يستحقّ.
class LiveSummaryScreen extends StatefulWidget {
  final int sessionId;
  const LiveSummaryScreen({super.key, required this.sessionId});

  @override
  State<LiveSummaryScreen> createState() => _LiveSummaryScreenState();
}

class _LiveSummaryScreenState extends State<LiveSummaryScreen> {
  late final Future<Map<String, dynamic>?> _summary =
      LiveSessionService().fetchSummary(sessionId: widget.sessionId);

  static String _duration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (h > 0) return '$h ساعة و$m دقيقة';
    return '$m دقيقة';
  }

  static double _money(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        appBar: AppBar(title: const Text('ملخص البث')),
        body: FutureBuilder<Map<String, dynamic>?>(
          future: _summary,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final d = snap.data;
            if (d == null) {
              return const Center(child: Text('انتهى البث — تعذّر تحميل الملخص'));
            }
            final rows = <(IconData, String, String)>[
              (Icons.timer_outlined, 'مدة البث', _duration(d['duration_seconds'] as int? ?? 0)),
              (Icons.visibility_outlined, 'أعلى عدد مشاهدين معاً', '${d['peak_viewer_count'] ?? 0}'),
              (Icons.people_outline, 'إجمالي المشاهدات', '${d['total_views'] ?? 0}'),
              (Icons.favorite_border, 'الإعجابات', '${d['likes_count'] ?? 0}'),
              (Icons.chat_bubble_outline, 'التعليقات', '${d['comments_count'] ?? 0}'),
              (Icons.shopping_bag_outlined, 'الحجوزات',
                  '${d['orders_count'] ?? 0} (${d['pieces_sold'] ?? 0} قطعة) — ${formatIqd(_money(d['orders_total']))}'),
              (Icons.gavel_outlined, 'المزادات',
                  '${d['auctions_won'] ?? 0} من ${d['auctions_count'] ?? 0} بيعت — ${formatIqd(_money(d['auctions_total']))}'),
              (Icons.person_add_alt_outlined, 'متابعون جدد', '${d['new_followers'] ?? 0}'),
            ];
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final r in rows)
                  Card(
                    child: ListTile(
                      leading: Icon(r.$1, color: AppColors.primary),
                      title: Text(r.$2),
                      trailing: Text(r.$3,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('تم'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
