import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/listing.dart';
import 'package:marketplace_app/models/user.dart';
import 'package:marketplace_app/providers/home_feed_provider.dart';

FixedListing _listing(int id, {String status = 'active'}) => FixedListing.fromJson({
      'id': id,
      'price': '1000.00',
      'deposit_percentage': '0.00',
      'deposit_amount': '0.00',
      'is_active': true,
      'item': {
        'id': id,
        'title': 'منتج $id',
        'description': 'd',
        'owner': {'id': 1, 'username': 'u1'},
        'images': const [],
        'status': status,
      },
    });

void main() {
  group('splitDiscoverPage', () {
    test('what the strips show waits for the end of the grid', () {
      final inGrid = <int>{};
      final split = splitDiscoverPage(
        [_listing(1), _listing(2), _listing(3)],
        inGrid: inGrid,
        above: {2},
      );
      expect(split.now.map((l) => l.id), [1, 3]);
      expect(split.later.map((l) => l.id), [2]);
      expect(inGrid, {1, 2, 3});
    });

    test('a listing enters the grid once, waiting ones included', () {
      final inGrid = <int>{1, 2};
      final split = splitDiscoverPage(
        [_listing(1), _listing(2), _listing(4)],
        inGrid: inGrid,
        above: {2},
      );
      expect(split.now.map((l) => l.id), [4]);
      expect(split.later, isEmpty);
    });

    test('a reserved listing is skipped', () {
      final split = splitDiscoverPage(
        [_listing(5, status: 'reserved'), _listing(6)],
        inGrid: <int>{},
        above: const {},
      );
      expect(split.now.map((l) => l.id), [6]);
    });
  });

  group('User.gender', () {
    test('read, kept and written back', () {
      final u = User.fromJson({
        'id': 1,
        'username': 'u',
        'email': '',
        'phone': '',
        'gender': 'female',
      });
      expect(u.gender, 'female');
      expect(u.toJson()['gender'], 'female');
      expect(u.copyWith(bio: 'x').gender, 'female');
      expect(u.copyWith(gender: 'male').gender, 'male');
    });

    test('missing for someone else, or from an older server', () {
      final u = User.fromJson({'id': 2, 'username': 'v', 'email': '', 'phone': ''});
      expect(u.gender, '');
    });
  });
}
