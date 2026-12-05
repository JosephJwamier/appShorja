import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/product.dart';
import 'package:marketplace_app/models/reservation.dart';
import 'package:marketplace_app/widgets/product/abroad_shipping_fields.dart';

Map<String, dynamic> _owner(int id) => {'id': id, 'username': 'u$id'};

Map<String, dynamic> _item({Map<String, dynamic>? abroad, Object? receiving}) => {
      'id': 7,
      'title': 'سماعات',
      'description': 'd',
      'owner': _owner(1),
      'images': const [],
      'abroad': abroad,
      'abroad_receiving_location': receiving,
    };

Map<String, dynamic> _reservation(Map<String, dynamic>? abroad,
        {bool canCancel = false, String status = 'completed'}) =>
    {
      'id': 3,
      'item': _item(),
      'buyer': _owner(2),
      'quantity': 1,
      'deposit_amount': '10000.00',
      'total_price': '100000.00',
      'status': status,
      'reserved_at': '2026-12-01T10:00:00Z',
      'expires_at': '2026-12-03T10:00:00Z',
      'completed_at': '2026-12-01T10:05:00Z',
      'time_remaining': 0,
      'can_cancel': canCancel,
      'can_approve': false,
      'buyer_approved': false,
      'abroad': abroad,
    };

Map<String, dynamic> _abroad({
  String stage = 'awaiting_shipment',
  bool isLate = false,
  bool canMarkShipped = false,
  String? shippedAt,
}) =>
    {
      'country': 'الصين',
      'min_days': 20,
      'max_days': 45,
      'expected_from': '2026-12-21',
      'expected_to': '2027-01-15',
      'stage': stage,
      'shipped_at': shippedAt,
      'tracking_number': shippedAt != null ? 'YT123' : null,
      'carrier': null,
      'arrived_at': null,
      'ship_by': '2026-12-08T10:05:00Z',
      'refund_from': '2027-01-22T10:05:00Z',
      'is_late': isLate,
      'can_mark_shipped': canMarkShipped,
      'can_mark_arrived': false,
    };

void main() {
  group('Product', () {
    test('an item from abroad carries its terms', () {
      final p = Product.fromJson(_item(
        abroad: {'country': 'الصين', 'min_days': 20, 'max_days': 45},
        receiving: {'id': 9, 'name': 'وكيل', 'city': 'البصرة'},
      ));
      expect(p.shipsFromAbroad, isTrue);
      expect(p.abroad!.fromCountry, 'من الصين');
      expect(p.abroad!.daysRange, '20–45 يوماً');
      expect(p.abroadReceivingLocationId, 9);
      expect(p.abroadReceivingLocationName, 'وكيل — البصرة');
    });

    test('an ordinary item has none', () {
      final p = Product.fromJson(_item());
      expect(p.shipsFromAbroad, isFalse);
      expect(p.abroadReceivingLocationId, isNull);
    });

    test('the window is counted from the day given', () {
      const t = AbroadTerms(country: 'تركيا', minDays: 10, maxDays: 10);
      final day = DateTime(2026, 12, 1);
      expect(t.earliestFrom(day), DateTime(2026, 12, 11));
      expect(t.latestFrom(day), DateTime(2026, 12, 11));
      expect(t.daysRange, '10 يوماً');
    });
  });

  group('AbroadDraft', () {
    AbroadDraft complete() => AbroadDraft()
      ..enabled = true
      ..minDays.text = '20'
      ..maxDays.text = '45'
      ..receivingLocationId = 9;

    test('off sends only the switch, so the server clears the rest', () {
      expect(AbroadDraft().toFields(), {'ships_from_abroad': 'false'});
      expect(AbroadDraft().validate(), isNull);
    });

    test('complete sends every field', () {
      expect(complete().validate(), isNull);
      expect(complete().toFields(), {
        'ships_from_abroad': 'true',
        'origin_country': 'الصين',
        'abroad_min_days': '20',
        'abroad_max_days': '45',
        'abroad_receiving_location_id': '9',
      });
    });

    test('each missing piece is named', () {
      expect((complete()..country = ' ').validate(), contains('البلد'));
      expect((complete()..minDays.text = '0').validate(), contains('أقل مدة'));
      expect((complete()..maxDays.text = '10').validate(), contains('أقصى مدة'));
      expect((complete()..maxDays.text = '500').validate(), contains('120'));
      expect((complete()..receivingLocationId = null).validate(),
          contains('عنوان استلام'));
    });

    test('editing starts from the product', () {
      final d = AbroadDraft.fromProduct(Product.fromJson(_item(
        abroad: {'country': 'تركيا', 'min_days': 5, 'max_days': 12},
        receiving: {'id': 4, 'name': 'مستودع', 'city': 'بغداد'},
      )));
      expect(d.enabled, isTrue);
      expect(d.country, 'تركيا');
      expect((d.minDays.text, d.maxDays.text), ('5', '12'));
      expect(d.receivingLocationId, 4);
    });
  });

  group('Reservation', () {
    test('parses the journey', () {
      final r = Reservation.fromJson(_reservation(_abroad(
          stage: 'shipped', shippedAt: '2026-12-04T09:00:00Z')));
      expect(r.abroad!.stage, 'shipped');
      expect(r.abroad!.trackingNumber, 'YT123');
      expect(r.abroad!.expectedTo, isNotNull);
      expect(r.abroad!.refundFrom, isNotNull);
    });

    test('an ordinary order has no journey', () {
      expect(Reservation.fromJson(_reservation(null)).abroad, isNull);
    });

    test('the seller is asked to ship, the buyer to decide when late', () {
      final toShip = Reservation.fromJson(
          _reservation(_abroad(canMarkShipped: true)));
      expect(toShip.needsAction(1), isTrue); // البائع
      expect(toShip.needsAction(2), isFalse); // المشتري ينتظر

      final late = Reservation.fromJson(_reservation(
          _abroad(stage: 'shipped', shippedAt: '2026-12-04T09:00:00Z', isLate: true),
          canCancel: true));
      expect(late.needsAction(2), isTrue);
    });
  });
}
