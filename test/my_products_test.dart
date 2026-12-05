import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/product.dart';
import 'package:marketplace_app/screens/my_items_screen.dart';
import 'package:marketplace_app/widgets/store/owner_item_sheet.dart';

Product _p(int id, String status, {String? listing, int quantity = 3}) =>
    Product.fromJson({
      'id': id,
      'title': 'منتج $id',
      'status': status,
      'quantity': quantity,
      'listing_type': ?listing,
    });

void main() {
  test('counts per filter match what each filter shows', () {
    final items = [
      _p(1, 'active', listing: 'fixed'),
      _p(2, 'active', listing: 'fixed'),
      _p(3, 'draft', listing: 'fixed'),
      _p(4, 'draft'),
      _p(5, 'reserved', listing: 'fixed'),
      _p(6, 'sold', listing: 'fixed', quantity: 0),
      _p(7, 'transferred'),
    ];
    final counts = countOwnerProducts(items);
    expect(counts[null], 7);
    for (final f in kOwnerProductFilters) {
      expect(
        counts[f.$3] ?? 0,
        filterOwnerProducts(items, f.$3, '').length,
        reason: f.$1,
      );
    }
  });

  test('every filter has an Arabic label and the list starts with all', () {
    expect(kOwnerProductFilters.first.$3, isNull);
    for (final f in kOwnerProductFilters) {
      expect(RegExp(r'[a-zA-Z]').hasMatch(f.$2), isFalse, reason: f.$1);
    }
  });

  group('the line under each product', () {
    test('says what to do next', () {
      expect(ownerItemHint(_p(1, 'draft')), contains('تنشره'));
      expect(
        ownerItemHint(_p(2, 'draft', listing: 'fixed')),
        contains('تعيده'),
      );
      expect(
        ownerItemHint(_p(3, 'draft', listing: 'auction')),
        contains('مزاده'),
      );
      expect(
        ownerItemHint(_p(4, 'reserved', listing: 'fixed')),
        contains('طلب'),
      );
      expect(
        ownerItemHint(_p(5, 'sold', listing: 'fixed', quantity: 0)),
        contains('زدها'),
      );
    });

    test('stays quiet when there is nothing to say', () {
      expect(ownerItemHint(_p(1, 'active', listing: 'fixed')), isNull);
      // نُقل إلى غيره: زيادة الكمية لا تعيده.
      expect(ownerItemHint(_p(2, 'transferred', quantity: 0)), isNull);
    });
  });
}
