import 'package:equatable/equatable.dart';
import 'package:opennutritracker/core/utils/calc/unit_calc.dart';

/// Physical dimension of an amount. Mass and volume are deliberately kept
/// apart: "200 g" of an ingredient against a "1 l" package is only
/// comparable via a density the app does not know, so the price stays
/// unknown instead of being guessed.
enum QuantityDimension { mass, volume, piece }

/// An amount normalized to a base unit: grams, millilitres or pieces.
class BaseQuantity extends Equatable {
  final QuantityDimension dimension;
  final double amount;

  /// True for units the app treats as "grams or millilitres" (`gml`,
  /// `g/ml`), which match either a mass or a volume package 1:1.
  final bool massOrVolume;

  const BaseQuantity(this.dimension, this.amount, {this.massOrVolume = false});

  bool isCompatibleWith(QuantityDimension other) {
    if (dimension == other) return true;
    return massOrVolume &&
        (other == QuantityDimension.mass || other == QuantityDimension.volume);
  }

  @override
  List<Object?> get props => [dimension, amount, massOrVolume];
}

/// Converts recipe ingredient amounts into [BaseQuantity].
class UnitConversion {
  const UnitConversion._();

  /// Returns null for units without a fixed conversion (e.g. `serving`).
  static BaseQuantity? toBase(double amount, String unit) {
    final u = unit.trim().toLowerCase();
    switch (u) {
      case 'g':
        return BaseQuantity(QuantityDimension.mass, amount);
      case 'kg':
        return BaseQuantity(QuantityDimension.mass, amount * 1000);
      case 'mg':
        return BaseQuantity(QuantityDimension.mass, amount / 1000);
      case 'oz':
        return BaseQuantity(QuantityDimension.mass, UnitCalc.ozToG(amount));
      case 'ml':
        return BaseQuantity(QuantityDimension.volume, amount);
      case 'cl':
        return BaseQuantity(QuantityDimension.volume, amount * 10);
      case 'dl':
        return BaseQuantity(QuantityDimension.volume, amount * 100);
      case 'l':
        return BaseQuantity(QuantityDimension.volume, amount * 1000);
      case 'fl oz':
      case 'fl.oz':
        return BaseQuantity(
          QuantityDimension.volume,
          UnitCalc.flOzToMl(amount),
        );
      case 'gml':
      case 'g/ml':
        return BaseQuantity(QuantityDimension.mass, amount, massOrVolume: true);
      case 'stück':
      case 'stk':
      case 'stk.':
      case 'st.':
      case 'piece':
      case 'pieces':
      case 'pcs':
        return BaseQuantity(QuantityDimension.piece, amount);
      default:
        return null;
    }
  }
}

/// Size of one store package, normalized to a base unit.
class PackageSize extends Equatable {
  final QuantityDimension dimension;

  /// Grams, millilitres or pieces in one package.
  final double baseAmount;

  const PackageSize(this.dimension, this.baseAmount);

  static const _number = r'(\d+(?:[.,]\d+)?)';
  static const _unit = r'(kg|g|mg|ml|cl|l|stück|stk\.?|st\.)';
  static final _multi = RegExp(
    '^$_number\\s*[x×]\\s*$_number\\s*$_unit\$',
    caseSensitive: false,
  );
  static final _single = RegExp('^$_number\\s*$_unit\$', caseSensitive: false);
  static final _inName = RegExp(
    '(?:^|[\\s(])$_number\\s*(kg|g|ml|l)(?=\$|[\\s,)])',
    caseSensitive: false,
  );

  /// Parses a store selling size like "500 g", "1,5 kg", "0,75 l",
  /// "6 Stück" or "4 x 125 g". Returns null for anything else.
  static PackageSize? tryParse(String? text) {
    if (text == null) return null;
    final t = text.trim().replaceAll('\u00a0', ' ');
    if (t.isEmpty) return null;
    final multi = _multi.firstMatch(t);
    if (multi != null) {
      final count = _toDouble(multi.group(1)!);
      final eachAmount = _toDouble(multi.group(2)!);
      if (count == null || eachAmount == null) return null;
      final each = _fromUnit(eachAmount, multi.group(3)!);
      if (each == null) return null;
      return _validated(PackageSize(each.dimension, each.baseAmount * count));
    }
    final single = _single.firstMatch(t);
    if (single == null) return null;
    final amount = _toDouble(single.group(1)!);
    if (amount == null) return null;
    return _validated(_fromUnit(amount, single.group(2)!));
  }

  /// Finds a package size in a product name ("H-Milch 1,5 % 1 l"). Only
  /// accepted when the name carries exactly one quantity, so a name like
  /// "2 x 200 g, 400 g" never yields a guess.
  static PackageSize? tryParseFromName(String? name) {
    if (name == null) return null;
    final matches = _inName.allMatches(name.replaceAll('\u00a0', ' ')).toList();
    if (matches.length != 1) return null;
    final m = matches.single;
    final amount = _toDouble(m.group(1)!);
    if (amount == null) return null;
    return _validated(_fromUnit(amount, m.group(2)!));
  }

  static PackageSize? _validated(PackageSize? size) =>
      size == null || size.baseAmount <= 0 ? null : size;

  static double? _toDouble(String s) => double.tryParse(s.replaceAll(',', '.'));

  static PackageSize? _fromUnit(double amount, String unit) {
    switch (unit.toLowerCase()) {
      case 'kg':
        return PackageSize(QuantityDimension.mass, amount * 1000);
      case 'g':
        return PackageSize(QuantityDimension.mass, amount);
      case 'mg':
        return PackageSize(QuantityDimension.mass, amount / 1000);
      case 'l':
        return PackageSize(QuantityDimension.volume, amount * 1000);
      case 'cl':
        return PackageSize(QuantityDimension.volume, amount * 10);
      case 'ml':
        return PackageSize(QuantityDimension.volume, amount);
      case 'stück':
      case 'stk':
      case 'stk.':
      case 'st.':
        return PackageSize(QuantityDimension.piece, amount);
      default:
        return null;
    }
  }

  @override
  List<Object?> get props => [dimension, baseAmount];
}
