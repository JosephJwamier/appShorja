import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/product.dart';
import 'package:marketplace_app/models/store.dart';
import 'package:marketplace_app/screens/my_store_screen.dart';
import 'package:marketplace_app/services/item_service.dart';
import 'package:marketplace_app/utils/formatters.dart';
import 'package:marketplace_app/widgets/store/owner_item_sheet.dart';

Product _p(int id, String status, {String? listing, String title = 'منتج'}) =>
    Product.fromJson({
      'id': id,
      'title': title,
      'status': status,
      'listing_type': ?listing,
    });

void main() {
  group('owner state', () {
    test('a draft that kept its price is paused, not a draft', () {
      expect(ownerStateOf(_p(1, 'draft', listing: 'fixed')), OwnerItemState.paused);
      expect(ownerStateOf(_p(2, 'draft')), OwnerItemState.draft);
      expect(ownerStateOf(_p(3, 'reserved')), OwnerItemState.reserved);
      expect(ownerStateOf(_p(4, 'transferred')), OwnerItemState.sold);
    });

    test('no status is shown in English', () {
      for (final s in ['active', 'draft', 'reserved', 'sold', 'transferred']) {
        final label = ownerStatusInfo(_p(1, s)).label;
        expect(RegExp(r'[a-z]').hasMatch(label), isFalse, reason: s);
      }
    });
  });

  test('filter and search the shelf', () {
    final items = [
      _p(1, 'active', title: 'ساعة ذهبية'),
      _p(2, 'draft', listing: 'fixed', title: 'حقيبة'),
      _p(3, 'sold', title: 'ساعة فضية'),
    ];
    expect(filterOwnerProducts(items, null, '').length, 3);
    expect(filterOwnerProducts(items, OwnerItemState.paused, '').single.id, 2);
    expect(filterOwnerProducts(items, null, 'ساعة').length, 2);
    expect(filterOwnerProducts(items, OwnerItemState.active, 'ساعة').single.id, 1);
  });

  group('store numbers', () {
    test('accepted', () {
      expect(storeContactError(''), isNull);
      expect(storeContactError('0770 123 4567'), isNull);
      expect(storeContactError('017123456'), isNull);
      expect(storeContactError('07701234567', whatsapp: true), isNull);
      expect(storeContactError('+971501234567', whatsapp: true), isNull);
    });

    test('refused', () {
      expect(storeContactError('call me'), isNotNull);
      expect(storeContactError('12'), isNotNull);
      expect(storeContactError('017123456', whatsapp: true), isNotNull);
    });
  });

  test('Iraqi month names', () {
    expect(formatDateAr(DateTime(2026, 3, 5)), '5 آذار 2026');
    expect(formatDateAr(DateTime(2026, 12, 1)), '1 كانون الأول 2026');
  });

  test('next page link becomes a client path', () {
    expect(nextPagePath(null), isNull);
    final path = nextPagePath('https://x.example/api/items/mine/?page=2&page_size=100');
    expect(path, '/items/mine/?page=2&page_size=100');
  });

  group('store', () {
    Store store() => Store.fromJson({
          'id': 5,
          'user': {'id': 1, 'username': 'x', 'email': '', 'phone': ''},
          'name': 'n',
          'created_at': '2026-09-17T00:00:00Z',
          'is_active': false,
          'suspended_by_admin': true,
          'level': 'silver',
          'badges': ['verified', 'silver'],
        });

    test('reads the platform suspension', () {
      expect(store().suspendedByAdmin, isTrue);
    });

    test('toggling keeps the badges and the suspension', () {
      final after = store().copyWith(isActive: true);
      expect(after.badges, ['verified', 'silver']);
      expect(after.level, 'silver');
      expect(after.suspendedByAdmin, isTrue);
    });
  });
}
