import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/ledger.dart';
import '../../providers/ledger_provider.dart';
import '../../providers/store_provider.dart';
import '../../theme/app_colors.dart';
import '../../utils/amount_input.dart';
import '../../utils/bidi.dart';
import '../../utils/formatters.dart';
import '../../utils/share_helper.dart';
import '../../widgets/ledger/sales_bar_chart.dart';
import '../main_shell.dart';
import 'contact_statement_screen.dart';
import 'contacts_screen.dart';
import 'dashboard_insights.dart';
import 'ledger_entries_screen.dart';
import 'quick_entry_sheet.dart';
import '../reservations_screen.dart';
import '../../widgets/store/owner_item_sheet.dart';
import '../../widgets/text_controller_scope.dart';

/// «لوحة» — أول تبويب في متجري، مرتّبة كما يفتحها التاجر كل يوم:
///   اليوم (المبيعات، الدرج، الهدف) ← الأزرار السريعة ← ما ينتظرك ←
///   أرقام الفترة ← من زار متجرك ← منتجات راكدة ← الديون (مع تذكير
///   بواتساب) ← الأكثر مبيعاً ← الدفتر.
class StoreDashboardTab extends StatefulWidget {
  const StoreDashboardTab({super.key});

  @override
  State<StoreDashboardTab> createState() => _StoreDashboardTabState();
}

class _StoreDashboardTabState extends State<StoreDashboardTab>
    with AutomaticKeepAliveClientMixin {
  double? _goal;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    SalesGoal.load().then((g) {
      if (mounted) setState(() => _goal = g);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // كل فتح لمتجري: الأرقام المحفوظة تبقى ظاهرة حتى تصل الجديدة، فلا
      // يرى البائع مبيعات الأمس بعد بيعة جديدة عبر التطبيق.
      final ledger = context.read<LedgerProvider>();
      ledger.loadDashboard();
      ledger.loadContacts();
    });
  }

  Future<void> _quick(LedgerKind kind) async {
    final entry = await showQuickEntrySheet(context, initialKind: kind);
    if (entry != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('سُجّل: ${entry.kind.label} ${formatNum(entry.amount)} IQD'),
        backgroundColor: AppColors.success,
      ));
    }
  }

  Future<void> _pickCustomRange(LedgerProvider ledger) async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      initialDateRange: ledger.customStart != null && ledger.customEnd != null
          ? DateTimeRange(start: ledger.customStart!, end: ledger.customEnd!)
          : null,
    );
    if (range != null) {
      ledger.loadDashboard(period: 'custom', start: range.start, end: range.end);
    }
  }

  Future<void> _editGoal() async {
    final result = await showDialog<double>(
      context: context,
      builder: (ctx) => TextControllerScope(
        initialText: _goal == null ? '' : amountText(_goal!),
        builder: (ctx, controller) => AlertDialog(
          title: const Text('هدف المبيعات اليومي'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('كم تريد أن تبيع كل يوم؟ نُريك كم بقي لتصل إليه.',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: const [AmountInputFormatter()],
                decoration: const InputDecoration(
                    suffixText: 'IQD', border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            if (_goal != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 0.0),
                child: const Text('بلا هدف'),
              ),
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('تراجع')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, parseAmount(controller.text) ?? 0),
              child: const Text('احفظ'),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    final goal = result > 0 ? result : null;
    await SalesGoal.save(goal);
    if (mounted) setState(() => _goal = goal);
  }

  void _shareToday(StoreDashboard d) {
    final store = context.read<StoreProvider>().myStore;
    shareLink(
      context,
      text: dailySummaryText(
        storeName: store?.name ?? '',
        today: d.today,
        day: DateTime.now(),
        receivables: d.receivables,
      ),
      subject: 'ملخص اليوم',
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Consumer<LedgerProvider>(
      builder: (context, ledger, _) {
        final d = ledger.dashboard;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
          children: [
            if (d != null) ...[
              _TodayCard(
                today: d.today,
                goal: _goal,
                onGoal: _editGoal,
                onShare: () => _shareToday(d),
              ),
              const SizedBox(height: 12),
            ],
            _QuickButtons(onTap: _quick),
            const SizedBox(height: 12),
            if (d != null) ...[
              _NeedsAction(d: d),
              const SizedBox(height: 18),
            ],
            _PeriodChips(
              selected: ledger.period,
              onSelect: (p) => p == 'custom' ? _pickCustomRange(ledger) : ledger.loadDashboard(period: p),
            ),
            const SizedBox(height: 12),
            if (ledger.dashboardError != null)
              _ErrorBox(message: ledger.dashboardError!, onRetry: () => ledger.loadDashboard())
            else if (d == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 60),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              _MoneyTiles(d: d),
              const SizedBox(height: 12),
              _Breakdown(d: d),
              const SizedBox(height: 16),
              _Card(
                title: 'المبيعات يومياً',
                child: SalesBarChart(points: d.summary.daily, start: d.summary.start, end: d.summary.end),
              ),
              const SizedBox(height: 12),
              _TrafficCard(d: d),
              if (d.staleItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                _StaleCard(items: d.staleItems),
              ],
              const SizedBox(height: 12),
              _Debtors(d: d),
              const SizedBox(height: 12),
              if (d.topItems.isNotEmpty) _TopItems(d: d),
              const SizedBox(height: 12),
              _Links(),
            ],
          ],
        );
      },
    );
  }
}

// ── today ────────────────────────────────────────────────────────────────

class _TodayCard extends StatelessWidget {
  final TodayGlance today;
  final double? goal;
  final VoidCallback onGoal;
  final VoidCallback onShare;
  const _TodayCard({
    required this.today,
    required this.goal,
    required this.onGoal,
    required this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final vsYesterday = compareLine(today.revenue, today.yesterdayRevenue, 'أمس');
    final vsWeek = compareLine(today.revenue, today.lastWeekRevenue, 'الأسبوع الماضي');
    final progress = goalProgress(today.revenue, goal);
    const onDark = Colors.white;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.primary, AppColors.primaryContainer],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('مبيعات اليوم',
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
              const Spacer(),
              InkWell(
                onTap: onShare,
                borderRadius: BorderRadius.circular(20),
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Row(
                    children: [
                      Icon(Icons.ios_share, size: 16, color: onDark),
                      SizedBox(width: 4),
                      Text('شارك الملخص',
                          style: TextStyle(color: onDark, fontSize: 12)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(formatIqd(today.revenue),
                style: const TextStyle(
                    color: onDark, fontSize: 30, fontWeight: FontWeight.w800)),
          ),
          Text(
            [
              '${today.salesCount} بيعة',
              if (vsYesterday.isNotEmpty) vsYesterday,
            ].join(' · '),
            style: const TextStyle(color: Colors.white, fontSize: 12.5),
          ),
          if (vsWeek.isNotEmpty)
            Text(vsWeek,
                style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MiniStat(
                  icon: Icons.point_of_sale,
                  label: 'في الدرج نقداً',
                  value: formatIqd(today.drawer),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MiniStat(
                  icon: Icons.payments_outlined,
                  label: 'صرفت اليوم',
                  value: formatIqd(today.expenses),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: onGoal,
            borderRadius: BorderRadius.circular(10),
            child: goal == null
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(Icons.flag_outlined, size: 16, color: onDark),
                        SizedBox(width: 6),
                        Text('ضع هدفاً يومياً للمبيعات',
                            style: TextStyle(
                                color: onDark,
                                fontSize: 12.5,
                                decoration: TextDecoration.underline,
                                decorationColor: onDark)),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.flag, size: 15, color: onDark),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              progress >= 1
                                  ? 'وصلت هدف اليوم 🎉'
                                  : 'بقي ${formatIqd(goal! - today.revenue)} لهدف اليوم',
                              style: const TextStyle(color: onDark, fontSize: 12.5),
                            ),
                          ),
                          Text('${(progress * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(
                                  color: onDark,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 7,
                          color: const Color(0xFFF7C948),
                          backgroundColor: Colors.white24,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _MiniStat({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: Colors.white70),
              const SizedBox(width: 4),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(value,
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
          ),
        ],
      ),
    );
  }
}

// ── quick buttons ────────────────────────────────────────────────────────

class _QuickButtons extends StatelessWidget {
  final ValueChanged<LedgerKind> onTap;
  const _QuickButtons({required this.onTap});

  @override
  Widget build(BuildContext context) {
    Widget button(LedgerKind kind, IconData icon, Color color, String label) => Expanded(
          child: Material(
            color: color,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => onTap(kind),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Column(
                  children: [
                    Icon(icon, color: Colors.white, size: 24),
                    const SizedBox(height: 6),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        );
    // تسديد الزبون صار زرّاً: هو ما يُسجّله التاجر بعد كل تذكير بالدين.
    return Row(
      children: [
        button(LedgerKind.saleCash, Icons.point_of_sale, AppColors.success, 'بيعة نقدية'),
        const SizedBox(width: 8),
        button(LedgerKind.saleCredit, Icons.receipt_long, AppColors.tertiary, 'بيع بالدين'),
        const SizedBox(width: 8),
        button(LedgerKind.paymentIn, Icons.savings_outlined, AppColors.secondary, 'تسديد زبون'),
        const SizedBox(width: 8),
        button(LedgerKind.expense, Icons.payments_outlined, AppColors.primary, 'مصروف'),
      ],
    );
  }
}

// ── period ───────────────────────────────────────────────────────────────

class _PeriodChips extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelect;
  const _PeriodChips({required this.selected, required this.onSelect});

  static const _periods = [
    ('today', 'اليوم'),
    ('week', 'الأسبوع'),
    ('month', 'الشهر'),
    ('year', 'السنة'),
    ('custom', 'مخصّص'),
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final p in _periods) ...[
            ChoiceChip(
              label: Text(p.$2),
              selected: selected == p.$1,
              onSelected: (_) => onSelect(p.$1),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

// ── money tiles ──────────────────────────────────────────────────────────

class _MoneyTiles extends StatelessWidget {
  final StoreDashboard d;
  const _MoneyTiles({required this.d});

  @override
  Widget build(BuildContext context) {
    final s = d.summary;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _Tile(
                label: 'المبيعات',
                value: s.revenue,
                sub: '${s.salesCount} بيعة',
                delta: _delta(s.revenue, d.previousRevenue),
                color: AppColors.success,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Tile(
                label: 'المصاريف',
                value: s.expenses + s.purchases,
                sub: s.purchases > 0 ? 'منها بضاعة ${formatNum(s.purchases)}' : null,
                delta: _delta(s.expenses + s.purchases,
                    d.previousExpenses + d.previousPurchases,
                    lowerIsBetter: true),
                color: AppColors.error,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _Tile(
                label: 'الصافي',
                value: s.net,
                sub: s.grossProfit != null
                    ? 'ربح إجمالي ${formatNum(s.grossProfit!)}'
                    : 'أضف كلفة المنتجات لحساب الربح',
                delta: _delta(s.net, d.previousNet),
                color: s.net >= 0 ? AppColors.onSurface : AppColors.error,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Tile(
                label: 'ديون لك',
                value: d.receivables,
                sub: d.debtorsCount == 0 ? 'لا ديون مفتوحة' : '${d.debtorsCount} زبون',
                color: AppColors.primaryContainer,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ContactsScreen(initialKind: ContactKind.customer)),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static double? _delta(double now, double before, {bool lowerIsBetter = false}) {
    if (before == 0) return null;
    final pct = (now - before) / before * 100;
    return lowerIsBetter ? -pct : pct;
  }
}

class _Tile extends StatelessWidget {
  final String label;
  final double value;
  final String? sub;
  final double? delta;
  final Color color;
  final VoidCallback? onTap;
  const _Tile({
    required this.label,
    required this.value,
    this.sub,
    this.delta,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.surfaceContainer),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(label, style: const TextStyle(fontSize: 12.5, color: AppColors.onSurfaceVariant)),
                  const Spacer(),
                  if (delta != null)
                    Text(
                      '${delta! >= 0 ? '▲' : '▼'} ${delta!.abs().toStringAsFixed(0)}%',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: delta! >= 0 ? AppColors.success : AppColors.error,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  formatNum(value),
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: color),
                ),
              ),
              if (sub != null)
                Text(sub!, style: const TextStyle(fontSize: 11, color: AppColors.onSurfaceVariant),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

class _Breakdown extends StatelessWidget {
  final StoreDashboard d;
  const _Breakdown({required this.d});

  @override
  Widget build(BuildContext context) {
    final s = d.summary;
    Widget part(String label, double v, Color c) => Expanded(
          child: Column(
            children: [
              Text(formatNum(v), style: TextStyle(fontWeight: FontWeight.bold, color: c)),
              Text(label, style: const TextStyle(fontSize: 11, color: AppColors.onSurfaceVariant)),
            ],
          ),
        );
    return _Card(
      title: 'من أين جاءت المبيعات',
      child: Row(
        children: [
          part('نقداً', s.salesCash, AppColors.success),
          part('بالدين', s.salesCredit, AppColors.tertiary),
          part('التطبيق', s.salesApp, AppColors.primaryContainer),
          part('تسديدات', s.paymentsIn, AppColors.secondary),
        ],
      ),
    );
  }
}

// ── needs action ─────────────────────────────────────────────────────────

class _NeedsAction extends StatelessWidget {
  final StoreDashboard d;
  const _NeedsAction({required this.d});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    void openOrders() => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => const ReservationsScreen(initialTab: 1)));
    void openChats() {
      Navigator.of(context).popUntil((r) => r.isFirst);
      mainShellKey.currentState?.jumpToTab(ShellTab.chats);
    }
    final a = d.attention;
    if (a.unreadChats > 0) {
      rows.add(_ActionRow(
        icon: Icons.mark_chat_unread_outlined, color: AppColors.error,
        text: a.unreadChats == 1
            ? 'زبون ينتظر ردّك في المحادثات'
            : '${a.unreadChats} زبائن ينتظرون ردّك في المحادثات',
        onTap: openChats));
    }
    if (a.pendingOffers > 0) {
      rows.add(_ActionRow(
        icon: Icons.local_offer_outlined, color: AppColors.tertiary,
        text: '${a.pendingOffers} عرض سعر ينتظر قبولك أو رفضك',
        onTap: openChats));
    }
    if (a.quietAuctions > 0) {
      rows.add(_ActionRow(
        icon: Icons.gavel_outlined, color: AppColors.secondary,
        text: '${a.quietAuctions} مزاد ينتهي خلال يوم بلا أي مزايدة',
        onTap: () => DefaultTabController.maybeOf(context)?.animateTo(2)));
    }
    if (d.pendingOrders > 0) {
      rows.add(_ActionRow(
        icon: Icons.hourglass_top, color: AppColors.tertiary,
        text: '${d.pendingOrders} حجز ينتظر دفع المشتري',
        onTap: openOrders));
    }
    if (d.awaitingHandover > 0) {
      rows.add(_ActionRow(
        icon: Icons.local_shipping_outlined, color: AppColors.primaryContainer,
        text: '${d.awaitingHandover} طلب مدفوع ينتظر التسليم',
        onTap: openOrders));
    }
    for (final v in d.lowStock) {
      rows.add(_ActionRow(
        icon: v.quantity == 0 ? Icons.remove_shopping_cart_outlined : Icons.inventory_2_outlined,
        color: v.quantity == 0 ? AppColors.error : AppColors.tertiary,
        text: v.quantity == 0
            ? 'نفد: ${isolate(v.itemTitle)}${v.label.isEmpty ? '' : ' — ${isolate(v.label)}'}'
            : 'بقي ${v.quantity}: ${isolate(v.itemTitle)}${v.label.isEmpty ? '' : ' — ${isolate(v.label)}'}',
        onTap: () => openOwnerItemById(context, v.itemId),
      ));
    }
    final waiting = rows.length;
    if (rows.isEmpty) {
      rows.add(const _ActionRow(
        icon: Icons.check_circle_outline, color: AppColors.success, text: 'لا شيء ينتظرك الآن'));
    }
    return _Card(
      title: waiting == 0 ? 'يحتاج إجراءك' : 'يحتاج إجراءك ($waiting)',
      trailing: Text('${d.activeItems} منتج نشط', style: const TextStyle(fontSize: 11.5, color: AppColors.onSurfaceVariant)),
      child: Column(children: rows),
    );
  }
}

class _ActionRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  final VoidCallback? onTap;
  const _ActionRow({required this.icon, required this.color, required this.text, this.onTap});

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
          // «التالي» في اتجاه القراءة. الأيقونة تنعكس في الشاشة العربية:
          // chevron_right يشير فيها إلى اليسار. chevron_left كان صحيحاً
          // حين كانت «متجري» من اليسار، وصار يشير إلى اليمين.
          if (onTap != null)
            const Icon(Icons.chevron_right, size: 18, color: AppColors.onSurfaceVariant),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: row);
  }
}

// ── debtors ──────────────────────────────────────────────────────────────

class _Debtors extends StatelessWidget {
  final StoreDashboard d;
  const _Debtors({required this.d});

  /// يفتح واتساب البائع برسالة تذكير جاهزة: هو من يضغط «إرسال».
  Future<void> _remind(BuildContext context, LedgerContact c) async {
    final store = context.read<StoreProvider>().myStore;
    final uri = whatsappUri(
      c.phone,
      debtReminderText(
          storeName: store?.name ?? '', customerName: c.name, balance: c.balance),
    );
    final messenger = ScaffoldMessenger.of(context);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      messenger.showSnackBar(const SnackBar(
        content: Text('تعذّر فتح واتساب لهذا الرقم'),
        backgroundColor: AppColors.error,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: 'أكبر الديون',
      trailing: TextButton(
        onPressed: () => Navigator.push(
          context, MaterialPageRoute(builder: (_) => const ContactsScreen(initialKind: ContactKind.customer))),
        child: const Text('الكل'),
      ),
      child: d.topDebtors.isEmpty
          ? const Text('لا ديون مفتوحة على أحد', style: TextStyle(fontSize: 12.5, color: AppColors.onSurfaceVariant))
          : Column(
              children: [
                for (final c in d.topDebtors)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: AppColors.primaryFixed,
                      child: Text(c.name.trim().isEmpty ? '؟' : c.name.trim().characters.first, style: const TextStyle(color: AppColors.onPrimaryFixed, fontWeight: FontWeight.bold)),
                    ),
                    title: Text(c.name, textDirection: titleDirectionOf(c.name), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: c.phone.isEmpty ? null : Text(isolateLtr(c.phone)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${formatNum(c.balance)} IQD',
                            style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryContainer)),
                        if (c.phone.trim().isNotEmpty)
                          IconButton(
                            tooltip: 'ذكّره بواتساب',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.notifications_active_outlined,
                                size: 20, color: AppColors.success),
                            onPressed: () => _remind(context, c),
                          ),
                      ],
                    ),
                    onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => ContactStatementScreen(contact: c))),
                  ),
                if (d.payables > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        const Icon(Icons.store_outlined, size: 16, color: AppColors.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text('عليك للمورّدين ${formatNum(d.payables)} IQD',
                              style: const TextStyle(fontSize: 12.5, color: AppColors.onSurfaceVariant)),
                        ),
                        TextButton(
                          onPressed: () => Navigator.push(
                            context, MaterialPageRoute(builder: (_) => const ContactsScreen(initialKind: ContactKind.supplier))),
                          child: const Text('المورّدون'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

class _TopItems extends StatelessWidget {
  final StoreDashboard d;
  const _TopItems({required this.d});

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: 'الأكثر مبيعاً',
      child: Column(
        children: [
          for (final t in d.topItems)
            InkWell(
              onTap: () => openOwnerItemById(context, t.itemId),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(child: Text(t.title, textDirection: titleDirectionOf(t.title), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Text('${t.units} قطعة', style: const TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant)),
                  const SizedBox(width: 10),
                  Text(formatNum(t.total), style: const TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
            ),
            ),
        ],
      ),
    );
  }
}

class _Links extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    Widget link(IconData icon, String label, Widget screen) => Expanded(
          child: OutlinedButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
            icon: Icon(icon, size: 18),
            label: Text(label),
          ),
        );
    return Row(
      children: [
        link(Icons.menu_book_outlined, 'الدفتر', const LedgerEntriesScreen()),
        const SizedBox(width: 8),
        link(Icons.people_outline, 'الزبائن', const ContactsScreen(initialKind: ContactKind.customer)),
        const SizedBox(width: 8),
        link(Icons.local_shipping_outlined, 'المورّدون', const ContactsScreen(initialKind: ContactKind.supplier)),
      ],
    );
  }
}

// ── who looked ───────────────────────────────────────────────────────────

class _TrafficCard extends StatelessWidget {
  final StoreDashboard d;
  const _TrafficCard({required this.d});

  @override
  Widget build(BuildContext context) {
    final t = d.traffic;
    Widget stat(String value, String label) => Expanded(
          child: Column(
            children: [
              Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text(label, style: const TextStyle(fontSize: 11, color: AppColors.onSurfaceVariant)),
            ],
          ),
        );
    return _Card(
      title: 'من زار متجرك',
      trailing: Text('${d.followers} متابع',
          style: const TextStyle(fontSize: 11.5, color: AppColors.onSurfaceVariant)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              stat('${t.views}', 'مشاهدة منتج'),
              stat('${t.visitors}', 'زائر'),
              stat('+${t.newFollowers}', 'متابع جديد'),
            ],
          ),
          if (t.views > 0 && d.summary.salesCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              'من كل ${(t.visitors / d.summary.salesCount).clamp(1, 9999).toStringAsFixed(0)} زوار تقريباً بيعة واحدة',
              style: const TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant),
            ),
          ],
          if (t.lookedNotBought.isNotEmpty) ...[
            const Divider(height: 20),
            const Text('يُشاهَد كثيراً ولا يُباع',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            const Text('جرّب سعراً أقرب، أو صوراً أوضح، أو اعرضه في بث مباشر.',
                style: TextStyle(fontSize: 11.5, color: AppColors.onSurfaceVariant)),
            for (final row in t.lookedNotBought)
              _ActionRow(
                icon: Icons.visibility_outlined,
                color: AppColors.tertiary,
                text: '${isolate(row.title)} — ${row.views} مشاهدة',
                onTap: () => openOwnerItemById(context, row.itemId),
              ),
          ],
        ],
      ),
    );
  }
}

// ── stale stock ──────────────────────────────────────────────────────────

class _StaleCard extends StatelessWidget {
  final List<StaleItem> items;
  const _StaleCard({required this.items});

  @override
  Widget build(BuildContext context) {
    return _Card(
      title: 'بضاعة راكدة',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('لم تُبَع منذ أكثر من شهر. خصم بسيط أو عرضها في بث يحرّكها.',
              style: TextStyle(fontSize: 11.5, color: AppColors.onSurfaceVariant)),
          const SizedBox(height: 4),
          for (final it in items)
            _ActionRow(
              icon: Icons.hourglass_bottom,
              color: AppColors.onSurfaceVariant,
              text: '${isolate(it.title)} — ${it.days} يوماً',
              onTap: () => openOwnerItemById(context, it.itemId),
            ),
        ],
      ),
    );
  }
}

// ── shared bits ──────────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;
  const _Card({required this.title, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.surfaceContainer),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorBox({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.errorContainer, borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          Text(message, style: const TextStyle(color: AppColors.onErrorContainer)),
          TextButton(onPressed: onRetry, child: const Text('إعادة المحاولة')),
        ],
      ),
    );
  }
}
