import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/listing.dart';
import 'package:marketplace_app/models/product.dart';
import 'package:marketplace_app/providers/home_feed_provider.dart';
import 'package:marketplace_app/widgets/home/home_product_card.dart';
import 'package:marketplace_app/widgets/home/home_sections.dart';

FixedListing _listing({
  int sold = 0,
  String? city,
  String price = '20000.00',
  String? original,
}) =>
    FixedListing.fromJson({
      'id': 7,
      'price': price,
      'original_price': ?original,
      'deposit_percentage': '0.00',
      'deposit_amount': '0.00',
      'item': {
        'id': 3,
        'title': 'ساعة',
        'status': 'active',
        'sold_count': sold,
        'current_location': ?(city == null ? null : {'city': city}),
        'created_at': '2026-11-30T10:00:00Z',
      },
    });

Widget _host(Widget child) => MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: Center(child: SizedBox(width: 180, height: 330, child: child))),
      ),
    );

void main() {
  test('the strongest categories come first, the rest keep their order', () {
    final ordered = orderByInterest([1, 2, 3, 4, 5], (x) => x, [4, 2]);
    expect(ordered, [4, 2, 1, 3, 5]);
    expect(orderByInterest([1, 2, 3], (x) => x, const []), [1, 2, 3]);
  });

  test('auction countdown', () {
    expect(auctionCountdown(const Duration(minutes: 5, seconds: 3)), '05:03');
    expect(auctionCountdown(const Duration(hours: 2, minutes: 1)), '02:01:00');
    expect(auctionCountdown(const Duration(seconds: -1)), 'انتهى');
  });

  test('a product reads when it was posted and its city', () {
    final p = Product.fromJson({
      'id': 1,
      'created_at': '2026-11-30T10:00:00Z',
      'current_location': {'city': ' البصرة '},
    });
    expect(p.createdAt, isNotNull);
    expect(p.city, 'البصرة');
    expect(Product.fromJson({'id': 2}).city, isNull);
  });

  testWidgets('a new product does not say «0 مباع»', (tester) async {
    await tester.pumpWidget(_host(HomeProductCard(listing: _listing())));
    expect(find.textContaining('مباع'), findsNothing);
  });

  testWidgets('a sold count and the city show when there is one', (tester) async {
    await tester.pumpWidget(_host(HomeProductCard(listing: _listing(sold: 4, city: 'أربيل'))));
    expect(find.text('4 مباع'), findsOneWidget);
    expect(find.text('أربيل'), findsOneWidget);
  });

  testWidgets('the price before the discount is struck through', (tester) async {
    await tester.pumpWidget(_host(HomeProductCard(
        listing: _listing(price: '15000.00', original: '20000.00'))));
    final struck = tester.widgetList<Text>(find.byType(Text)).where(
        (t) => t.style?.decoration == TextDecoration.lineThrough);
    expect(struck, isNotEmpty);
  });
}
