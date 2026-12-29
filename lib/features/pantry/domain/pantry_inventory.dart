import 'package:equatable/equatable.dart';

/// A scan from the kitchen scanner or a manual add/remove in the app.
///
/// Same JSON in the "Scans" sheet, from the scanner and from the app:
/// `{schema, id, device, seq, at, mode, barcode, owner}`.
class PantryEvent extends Equatable {
  static const schema = 1;

  /// `<device>-<seq>`; a retry of the same scan keeps its id.
  final String id;
  final String device;
  final int seq;
  final DateTime at;

  /// True for "add one pack", false for "pack used up".
  final bool add;
  final String barcode;

  /// Whose pantry; empty means the single user's.
  final String owner;

  const PantryEvent({
    required this.id,
    required this.device,
    required this.seq,
    required this.at,
    required this.add,
    required this.barcode,
    this.owner = '',
  });

  /// Adds in the app and from receipts are never scanner bounce.
  bool get fromApp => device.startsWith('app-') || device.startsWith('bon-');

  Map<String, dynamic> toJson() => {
    'schema': schema,
    'id': id,
    'device': device,
    'seq': seq,
    'at': at.toUtc().toIso8601String(),
    'mode': add ? 'add' : 'remove',
    'barcode': barcode,
    'owner': owner,
  };

  /// Null for anything that is not a readable event.
  static PantryEvent? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final device = json['device'];
    final seq = json['seq'];
    final at = json['at'] is String ? DateTime.tryParse(json['at']) : null;
    final mode = json['mode'];
    final barcode = json['barcode']?.toString().trim();
    final owner = json['owner'];
    if (id is! String ||
        id.isEmpty ||
        device is! String ||
        at == null ||
        (mode != 'add' && mode != 'remove') ||
        barcode == null ||
        barcode.isEmpty) {
      return null;
    }
    return PantryEvent(
      id: id,
      device: device,
      seq: seq is num ? seq.toInt() : int.tryParse('$seq') ?? 0,
      at: at.toUtc(),
      add: mode == 'add',
      barcode: barcode,
      owner: owner is String ? owner.trim() : '',
    );
  }

  @override
  List<Object?> get props => [id, device, seq, at, add, barcode, owner];
}

/// What one confirmed cook took from the pantry, or the undo of one.
class PantryCook extends Equatable {
  /// The cooked event id; the "Gekocht" sheet keeps one row per id.
  final String id;
  final DateTime at;

  /// Packs used per barcode (0.25 = a quarter of a pack).
  final Map<String, double> used;

  /// Set on an undo record: the id of the cook it cancels.
  final String? undoes;

  const PantryCook({
    required this.id,
    required this.at,
    this.used = const {},
    this.undoes,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': at.toUtc().toIso8601String(),
    'used': used,
    'undoes': ?undoes,
  };

  static PantryCook? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final at = json['at'] is String ? DateTime.tryParse(json['at']) : null;
    final used = json['used'];
    final undoes = json['undoes'];
    if (id is! String || id.isEmpty || at == null || used is! Map) {
      return null;
    }
    return PantryCook(
      id: id,
      at: at.toUtc(),
      used: {
        for (final e in used.entries)
          if (e.value is num && (e.value as num) > 0)
            '${e.key}': (e.value as num).toDouble(),
      },
      undoes: undoes is String && undoes.isNotEmpty ? undoes : null,
    );
  }

  @override
  List<Object?> get props => [id, at, used, undoes];
}

/// Stock of one product: the remaining share of each open pack, oldest
/// first (1.0 = full).
typedef PantryStock = Map<String, List<double>>;

abstract final class PantryFold {
  /// Repeats of the same scan from one scanner within this are bounce.
  static const bounce = Duration(seconds: 3);
  static const _empty = 1e-6;

  /// The stock that [events] and [cooks] leave, in time order (ties by
  /// id), whatever order they arrive in. Each id counts once; events of
  /// another [me] are ignored; removing what is not there changes
  /// nothing, so stock is never negative.
  static PantryStock fold(
    Iterable<PantryEvent> events,
    Iterable<PantryCook> cooks, {
    String me = '',
  }) {
    final undone = {for (final c in cooks) ?c.undoes};
    final ops =
        <({DateTime at, String id, Object op})>[
          for (final e in {for (final e in events) e.id: e}.values)
            if (_isMine(e.owner, me)) (at: e.at, id: e.id, op: e),
          for (final c in {for (final c in cooks) c.id: c}.values)
            if (c.undoes == null && !undone.contains(c.id))
              (at: c.at, id: c.id, op: c),
        ]..sort(
          (a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.id.compareTo(b.id),
        );

    final stock = <String, List<double>>{};
    final lastByDevice = <String, PantryEvent>{};
    for (final (:op, at: _, id: _) in ops) {
      switch (op) {
        case PantryEvent e:
          final last = lastByDevice[e.device];
          if (!e.fromApp &&
              last != null &&
              last.add == e.add &&
              last.barcode == e.barcode &&
              last.owner == e.owner &&
              e.at.difference(last.at) < bounce) {
            continue;
          }
          lastByDevice[e.device] = e;
          final packs = stock.putIfAbsent(e.barcode, () => []);
          if (e.add) {
            packs.add(1);
          } else if (packs.isNotEmpty) {
            packs.removeAt(_mostUsed(packs));
          }
        case PantryCook c:
          for (final MapEntry(key: barcode, value: amount) in c.used.entries) {
            final packs = stock[barcode] ?? [];
            var left = amount;
            while (left > _empty && packs.isNotEmpty) {
              final i = _mostUsed(packs);
              final take = left < packs[i] ? left : packs[i];
              packs[i] -= take;
              left -= take;
              if (packs[i] <= _empty) packs.removeAt(i);
            }
          }
      }
    }
    stock.removeWhere((_, packs) => packs.isEmpty);
    return stock;
  }

  static bool _isMine(String owner, String me) =>
      owner.isEmpty ||
      me.trim().isEmpty ||
      owner.toLowerCase() == me.trim().toLowerCase();

  /// The open pack with the least left.
  static int _mostUsed(List<double> packs) {
    var best = 0;
    for (var i = 1; i < packs.length; i++) {
      if (packs[i] < packs[best]) best = i;
    }
    return best;
  }
}

/// Name, nutrition per 100 g and pack size of a barcode, as found when it
/// was first seen.
class PantryProduct extends Equatable {
  final String? name;
  final double? kcal;
  final double? protein;
  final double? carbs;
  final double? fat;

  /// Grams (or ml) in one pack, when known.
  final double? packGrams;

  const PantryProduct({
    this.name,
    this.kcal,
    this.protein,
    this.carbs,
    this.fat,
    this.packGrams,
  });

  PantryProduct withName(String name) => PantryProduct(
    name: name,
    kcal: kcal,
    protein: protein,
    carbs: carbs,
    fat: fat,
    packGrams: packGrams,
  );

  Map<String, dynamic> toJson() => {
    'name': ?name,
    'kcal': ?kcal,
    'protein': ?protein,
    'carbs': ?carbs,
    'fat': ?fat,
    'packGrams': ?packGrams,
  };

  factory PantryProduct.fromJson(Map<String, dynamic> json) {
    double? n(String key) => (json[key] as num?)?.toDouble();
    return PantryProduct(
      name: json['name'] as String?,
      kcal: n('kcal'),
      protein: n('protein'),
      carbs: n('carbs'),
      fat: n('fat'),
      packGrams: n('packGrams'),
    );
  }

  @override
  List<Object?> get props => [name, kcal, protein, carbs, fat, packGrams];
}

/// One row of the pantry screen and the "Vorrat" sheet.
class PantryItem extends Equatable {
  final String barcode;
  final PantryProduct? product;
  final List<double> packs;

  const PantryItem({required this.barcode, this.product, required this.packs});

  /// The product name, or the receipt name of a `bon:` key.
  String? get name =>
      product?.name ??
      (barcode.startsWith('bon:')
          ? barcode.substring(4).replaceAll('_', ' ')
          : null);

  /// Packs left, e.g. 1.5.
  double get amount => packs.fold(0, (sum, p) => sum + p);

  @override
  List<Object?> get props => [barcode, product, packs];
}
