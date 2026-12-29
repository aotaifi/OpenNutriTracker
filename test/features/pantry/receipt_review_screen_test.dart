import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_import.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_matcher.dart';
import 'package:opennutritracker/features/pantry/presentation/receipt_review_screen.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';
import 'package:opennutritracker/generated/l10n.dart';

ReceiptLineItem _item(String name, ReceiptLineKind kind, {double qty = 1}) =>
    ReceiptLineItem(
      name: name,
      kind: kind,
      quantity: qty,
      unit: ReceiptQuantityUnit.piece,
      unitPriceCents: null,
      totalCents: 100,
    );

class _NoStore extends Fake implements PantryStore {}

ReceiptDraft _draft({bool duplicate = false}) {
  final items = [
    _item('HAFERFL.ZART', ReceiptLineKind.product),
    _item('JOGHURT', ReceiptLineKind.product, qty: 2),
    _item('PFAND', ReceiptLineKind.deposit),
  ];
  return ReceiptDraft(
    fingerprint: 'fp',
    store: 'aldi',
    receipt: ParsedReceipt(
      purchasedAt: DateTime(2026, 12, 28, 17, 31),
      totalCents: 300,
      printedItemCount: null,
      items: items,
      unparsedLines: const [],
    ),
    rows: [
      ReceiptRow(
        1,
        items[0],
        const ProductMatch('400', PantryProduct(name: 'Haferflocken Zart')),
      ),
      ReceiptRow(2, items[1], null),
      ReceiptRow(3, items[2], null),
    ],
    duplicate: duplicate,
  );
}

void main() {
  late List<ReceiptDraft> applied;

  Future<void> pump(WidgetTester tester, ReceiptDraft draft) async {
    applied = [];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: const [
          S.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: S.supportedLocales,
        home: ReceiptReviewScreen(
          draft: draft,
          matcher: ReceiptMatcher(
            _NoStore(),
            (query, store) async => [
              const ProductMatch('500', PantryProduct(name: 'Naturjoghurt')),
            ],
          ),
          onApply: (d) async {
            applied.add(d);
            return 3;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows matches, unticks deposit, corrects and applies', (
    tester,
  ) async {
    final draft = _draft();
    await pump(tester, draft);
    expect(find.text('Haferflocken Zart'), findsOneWidget);
    expect(find.text('HAFERFL.ZART'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
    expect(boxes.map((b) => b.value), [true, true, false]);

    // One more yoghurt, then pick the right product for it.
    await tester.tap(find.byIcon(Icons.add).at(1));
    await tester.pump();
    expect(draft.rows[1].quantity, 3);
    await tester.tap(find.text('JOGHURT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Naturjoghurt'));
    await tester.pumpAndSettle();
    expect(draft.rows[1].match?.key, '500');
    expect(draft.rows[1].corrected, isTrue);

    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(applied, [draft]);
  });

  testWidgets('an imported receipt cannot be applied again', (tester) async {
    await pump(tester, _draft(duplicate: true));
    expect(find.text('Schon importiert'), findsOneWidget);
    final apply = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Übernehmen'),
    );
    expect(apply.onPressed, isNull);
  });

  testWidgets('nothing ticked, nothing to apply', (tester) async {
    await pump(tester, _draft());
    for (final box in find.byType(Checkbox).evaluate().toList().take(2)) {
      await tester.tap(find.byWidget(box.widget));
    }
    await tester.pump();
    final apply = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Übernehmen'),
    );
    expect(apply.onPressed, isNull);
  });
}
