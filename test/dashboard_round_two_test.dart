import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/ledger.dart';
import 'package:marketplace_app/screens/ledger/dashboard_insights.dart';

void main() {
  group('compare', () {
    test('up, down, same, and nothing to compare', () {
      expect(compareLine(125, 100, 'أمس'), '▲ 25% عن أمس');
      expect(compareLine(50, 100, 'أمس'), '▼ 50% عن أمس');
      expect(compareLine(100, 100, 'أمس'), 'مثل أمس');
      expect(compareLine(10, 0, 'أمس'), 'لا مبيعات أمس للمقارنة');
      expect(compareLine(0, 0, 'أمس'), '');
    });
  });

  group('debt reminder', () {
    test('names the customer, the store and the amount', () {
      final text = debtReminderText(
          storeName: 'متجر النور', customerName: 'أبو علي', balance: 45000);
      expect(text, contains('أبو علي'));
      expect(text, contains('متجر النور'));
      expect(text, contains('45,000'));
    });

    test('opens WhatsApp only for a real number', () {
      expect(whatsappUri('', 'x'), isNull);
      expect(whatsappUri('0770', 'x'), isNull);
      final uri = whatsappUri('07701234567', 'مرحبا')!;
      expect(uri.host, 'wa.me');
      expect(uri.path, '/9647701234567');
      expect(uri.queryParameters['text'], 'مرحبا');
    });
  });

  test('the daily summary carries the day, the drawer and the debts', () {
    final text = dailySummaryText(
      storeName: 'متجر النور',
      today: const TodayGlance(
          revenue: 50000, salesCount: 3, salesApp: 20000, drawer: 31000,
          expenses: 4000, yesterdayRevenue: 40000),
      day: DateTime(2026, 12, 1),
      receivables: 90000,
    );
    expect(text, contains('1 كانون الأول 2026'));
    expect(text, contains('3 بيعة'));
    expect(text, contains('عبر التطبيق'));
    expect(text, contains('في الدرج'));
    expect(text, contains('ديون لك'));
    expect(text, contains('▲ 25% عن أمس'));
  });

  test('goal progress stays between 0 and 1', () {
    expect(goalProgress(50, 100), 0.5);
    expect(goalProgress(150, 100), 1.0);
    expect(goalProgress(50, null), 0);
  });

  test('the new dashboard parts are read, and missing ones are empty', () {
    final d = StoreDashboard.fromJson({
      'summary': {
        'start': '2026-12-01T00:00:00Z',
        'end': '2026-12-02T00:00:00Z',
        'daily': [],
      },
      'today': {'revenue': '50000.00', 'sales_count': 2, 'drawer': '31000.00'},
      'attention': {'unread_chats': 2, 'pending_offers': 1, 'quiet_auctions': 0},
      'traffic': {
        'views': 8,
        'visitors': 4,
        'new_followers': 1,
        'looked_not_bought': [
          {'item_id': 3, 'item__title': 'حقيبة', 'views': 4}
        ],
      },
      'stale_items': [
        {'item_id': 9, 'title': 'قديم', 'days': 60}
      ],
    });
    expect(d.today.drawer, 31000);
    expect(d.attention.unreadChats, 2);
    expect(d.traffic.lookedNotBought.single.title, 'حقيبة');
    expect(d.staleItems.single.days, 60);

    final old = StoreDashboard.fromJson({
      'summary': {
        'start': '2026-12-01T00:00:00Z',
        'end': '2026-12-02T00:00:00Z',
        'daily': [],
      },
    });
    expect(old.today.revenue, 0);
    expect(old.staleItems, isEmpty);
  });
}
