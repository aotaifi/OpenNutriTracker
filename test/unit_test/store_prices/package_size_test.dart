import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';

void main() {
  group('PackageSize.tryParse', () {
    const mass = QuantityDimension.mass;
    const volume = QuantityDimension.volume;
    const piece = QuantityDimension.piece;

    final cases = <String, PackageSize?>{
      '500 g': const PackageSize(mass, 500),
      '1 kg': const PackageSize(mass, 1000),
      '1,5 kg': const PackageSize(mass, 1500),
      '0.75 l': const PackageSize(volume, 750),
      '1 l': const PackageSize(volume, 1000),
      '250 ml': const PackageSize(volume, 250),
      '33 cl': const PackageSize(volume, 330),
      '10 Stück': const PackageSize(piece, 10),
      '6 Stk.': const PackageSize(piece, 6),
      '4 x 125 g': const PackageSize(mass, 500),
      '2×1,5 l': const PackageSize(volume, 3000),
      '500\u00a0g': const PackageSize(mass, 500),
      '0 g': null,
      'ca. 1 kg': null,
      '1 Packung': null,
      '': null,
    };

    cases.forEach((text, expected) {
      test('"$text"', () => expect(PackageSize.tryParse(text), expected));
    });

    test('null', () => expect(PackageSize.tryParse(null), isNull));
  });

  group('PackageSize.tryParseFromName', () {
    test('takes the single quantity in a name', () {
      expect(
        PackageSize.tryParseFromName('Frische Vollmilch 3,5 % 1 l'),
        const PackageSize(QuantityDimension.volume, 1000),
      );
      expect(
        PackageSize.tryParseFromName('Frische Bio-Milch 1,5 % 1 l, fettarm'),
        const PackageSize(QuantityDimension.volume, 1000),
      );
      expect(
        PackageSize.tryParseFromName('Bio-Hähnchenbrustfilet 80 g, gebacken'),
        const PackageSize(QuantityDimension.mass, 80),
      );
    });

    test('refuses names with no or several quantities', () {
      expect(PackageSize.tryParseFromName('Glasbehälter, Grün'), isNull);
      expect(PackageSize.tryParseFromName('Duo 2 x 200 g, 400 g'), isNull);
    });

    test('takes a multipack in a name as the whole pack', () {
      // Without this the "150 g" alone was read as the package and every
      // portion cost four times what it should.
      expect(
        PackageSize.tryParseFromName('Joghurt 3,5 % Fett 4 x 150 g, mild'),
        const PackageSize(QuantityDimension.mass, 600),
      );
      expect(
        PackageSize.tryParseFromName('Mineralwasser 6 x 1,5 l'),
        const PackageSize(QuantityDimension.volume, 9000),
      );
      expect(
        PackageSize.tryParseFromName('Mineralwasser (6×1,5 l)'),
        const PackageSize(QuantityDimension.volume, 9000),
      );
    });
  });

  group('UnitConversion.toBase', () {
    test('mass units', () {
      expect(UnitConversion.toBase(200, 'g')!.amount, 200);
      expect(UnitConversion.toBase(1.5, 'kg')!.amount, 1500);
      expect(UnitConversion.toBase(500, 'mg')!.amount, 0.5);
      expect(UnitConversion.toBase(1, 'oz')!.amount, closeTo(28.35, 0.01));
      expect(UnitConversion.toBase(1, 'kg')!.dimension, QuantityDimension.mass);
    });

    test('volume units', () {
      expect(UnitConversion.toBase(0.5, 'l')!.amount, 500);
      expect(UnitConversion.toBase(250, 'ml')!.amount, 250);
      expect(UnitConversion.toBase(2, 'dl')!.amount, 200);
      expect(
        UnitConversion.toBase(1, 'l')!.dimension,
        QuantityDimension.volume,
      );
    });

    test('pieces', () {
      final q = UnitConversion.toBase(3, 'Stück')!;
      expect(q.dimension, QuantityDimension.piece);
      expect(q.amount, 3);
    });

    test('g/ml matches either mass or volume, nothing else does', () {
      final gml = UnitConversion.toBase(100, 'gml')!;
      expect(gml.isCompatibleWith(QuantityDimension.mass), isTrue);
      expect(gml.isCompatibleWith(QuantityDimension.volume), isTrue);
      expect(gml.isCompatibleWith(QuantityDimension.piece), isFalse);

      final grams = UnitConversion.toBase(100, 'g')!;
      expect(grams.isCompatibleWith(QuantityDimension.volume), isFalse);
    });

    test('serving and unknown units have no fixed conversion', () {
      expect(UnitConversion.toBase(1, 'serving'), isNull);
      expect(UnitConversion.toBase(1, 'cup'), isNull);
    });
  });
}
