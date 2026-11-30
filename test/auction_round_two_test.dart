import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/auction.dart';
import 'package:marketplace_app/services/auction_service.dart';
import 'package:marketplace_app/widgets/auction/auto_bid_sheet.dart';

Map<String, dynamic> _auctionJson({Map<String, dynamic>? extra}) {
  final now = DateTime.now().toUtc();
  return {
    'id': 7,
    'item': {'id': 1, 'title': 'ساعة'},
    'starting_price': '10000.00',
    'current_price': '12000.00',
    'minimum_increment': '1000.00',
    'bid_deposit': '0.00',
    'start_time': now.subtract(const Duration(hours: 1)).toIso8601String(),
    'end_time': now.add(const Duration(hours: 1)).toIso8601String(),
    'status': 'active',
    'bids': [],
    'bid_count': 2,
    'time_remaining': 3600,
    ...?extra,
  };
}

void main() {
  group('Auction', () {
    test('reminder and auto-bid ceiling are read', () {
      final a = Auction.fromJson(_auctionJson(extra: {
        'is_reminder_set': true,
        'my_auto_bid': {'max_amount': '25000.00', 'is_active': true},
      }));
      expect(a.isReminderSet, isTrue);
      expect(a.myAutoBidMax, 25000);

      final bare = Auction.fromJson(_auctionJson());
      expect(bare.isReminderSet, isFalse);
      expect(bare.myAutoBidMax, isNull);
    });

    test('copyWith keeps or clears the ceiling', () {
      final a = Auction.fromJson(_auctionJson(extra: {
        'my_auto_bid': {'max_amount': '25000.00'},
      }));
      expect(a.copyWith(currentPrice: 13000).myAutoBidMax, 25000);
      expect(a.copyWith(clearAutoBid: true).myAutoBidMax, isNull);
    });

    test('an auction whose end has passed is ended, whatever the fetch said',
        () {
      final past = DateTime.now().toUtc().subtract(const Duration(seconds: 5));
      final a = Auction.fromJson(_auctionJson(extra: {
        'end_time': past.toIso8601String(),
        'time_remaining': 3600, // stale number from when it was fetched
      }));
      expect(a.isActive, isFalse);
      expect(a.isEnded, isTrue);
    });

    test('cancelled reads as cancelled, not active', () {
      final a = Auction.fromJson(_auctionJson(extra: {'status': 'cancelled'}));
      expect(a.isCancelled, isTrue);
      expect(a.isActive, isFalse);
    });
  });

  group('BidOutcome', () {
    test('reads what the auction became', () {
      final o = BidOutcome.fromResponse(
        '{"success": true, "message": "قُبلت", "auction": {"current_price": "14000.00", '
        '"minimum_next_bid": "15000.00", "is_winning": false}}',
        fallback: 'x',
        okFallback: 'y',
      );
      expect(o.success, isTrue);
      expect(o.currentPrice, 14000);
      expect(o.minimumNextBid, 15000);
      expect(o.isWinning, isFalse);
    });

    test('reads the auto-bid ceiling', () {
      final o = BidOutcome.fromResponse(
        '{"success": true, "message": "m", "auto_bid": {"max_amount": "30000.00", "is_active": true}}',
        fallback: 'x',
        okFallback: 'y',
      );
      expect(o.autoBidMax, 30000);
      expect(o.autoBidActive, isTrue);
    });

    test('junk is a failure, not a crash', () {
      final o = BidOutcome.fromResponse('<html>', fallback: 'x', okFallback: 'y');
      expect(o.success, isFalse);
    });
  });

  group('AutoBidSheet', () {
    Future<AutoBidChoice?> open(WidgetTester tester, {double? currentMax}) async {
      AutoBidChoice? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showAutoBidSheet(
                  context,
                  minimumNextBid: 13000,
                  increment: 1000,
                  currentMax: currentMax,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('a ceiling below the next bid is refused in the sheet',
        (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), '12000');
      await tester.tap(find.text('فعّل'));
      await tester.pumpAndSettle();
      expect(find.textContaining('أو أكثر'), findsOneWidget);
      expect(find.byType(AutoBidSheet), findsOneWidget);
    });

    testWidgets('a suggestion fills the amount', (tester) async {
      await open(tester);
      // Five steps above 13,000.
      await tester.tap(find.byType(ActionChip).first);
      await tester.pump();
      expect(find.text('18,000'), findsOneWidget);
    });

    testWidgets('an active ceiling can be stopped', (tester) async {
      await open(tester, currentMax: 25000);
      expect(find.text('حدّث الحد'), findsOneWidget);
      expect(find.text('أوقف المزايدة التلقائية'), findsOneWidget);
    });
  });
}
