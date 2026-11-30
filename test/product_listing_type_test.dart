import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/product.dart';

void main() {
  test('listing type is read; missing means not listed', () {
    expect(Product.fromJson({'id': 1, 'listing_type': 'fixed'}).listingType, 'fixed');
    expect(Product.fromJson({'id': 2, 'listing_type': 'auction'}).listingType, 'auction');
    expect(Product.fromJson({'id': 3}).listingType, isNull);
  });
}
