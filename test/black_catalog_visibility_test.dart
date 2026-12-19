import 'package:flutter_test/flutter_test.dart';
import 'package:waypay_mobile/blacklist_plus/features/black_catalog/data/models/black_catalog_item.dart';
import 'package:waypay_mobile/blacklist_plus/features/black_catalog/data/models/debt.dart';

Debt debt({required String endingAt, bool paid = false}) =>
    Debt(id: 1, debtEndingAt: endingAt, payed: paid, blacklistId: 1);

BlackCatalogItem item({bool? isSwindler, List<Debt> debts = const []}) =>
    BlackCatalogItem(
      id: 1,
      fullname: 'Саидов Адам',
      isSwindler: isSwindler,
      debts: debts,
    );

void main() {
  group('видимость записи в поиске ЧС+', () {
    test('показывает человека из чёрного списка', () {
      expect(item(isSwindler: true).isVisibleSearchResult, isTrue);
    });

    test('показывает действующее неоплаченное оформление', () {
      final entry = item(
        isSwindler: false,
        debts: [debt(endingAt: '2099-12-31T00:00:00Z')],
      );

      expect(entry.isVisibleSearchResult, isTrue);
    });

    test('скрывает завершённое оформление', () {
      final entry = item(
        isSwindler: false,
        debts: [debt(endingAt: '2000-01-01T00:00:00Z')],
      );

      expect(entry.isVisibleSearchResult, isFalse);
    });

    test('скрывает оплаченное оформление даже до даты окончания', () {
      final entry = item(
        isSwindler: false,
        debts: [debt(endingAt: '2099-12-31T00:00:00Z', paid: true)],
      );

      expect(entry.isVisibleSearchResult, isFalse);
    });

    test('скрывает запись без ЧС и действующего оформления', () {
      expect(item(isSwindler: false).isVisibleSearchResult, isFalse);
    });
  });
}
