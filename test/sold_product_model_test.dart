import 'package:flutter_test/flutter_test.dart';
import 'package:waypay_mobile/features/sold_products/data/models/sold_product_model.dart';

void main() {
  group('SoldProductModel.totalAmount', () {
    test('returns the base price when surcharge data is absent', () {
      final product = SoldProductModel(
        id: 1,
        creditId: 10,
        name: 'Товар',
        price: 1000,
      );

      expect(product.totalAmount, 1000);
    });

    test('uses the surcharge percentage when amount is absent', () {
      final product = SoldProductModel(
        id: 1,
        creditId: 10,
        name: 'Товар',
        price: 1000,
        surcharge: 15,
      );

      expect(product.totalAmount, 1150);
    });

    test('prefers the explicit surcharge amount', () {
      final product = SoldProductModel(
        id: 1,
        creditId: 10,
        name: 'Товар',
        price: 1000,
        surcharge: 15,
        surchargeAmount: 200,
      );

      expect(product.totalAmount, 1200);
    });
  });
}
