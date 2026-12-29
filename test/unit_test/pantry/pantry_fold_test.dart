import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';

final _t0 = DateTime.utc(2026, 12, 29, 10);

PantryEvent scan(
  int seq, {
  bool add = true,
  String barcode = '111',
  int seconds = 0,
  String device = 'scanner1',
  String owner = '',
}) => PantryEvent(
  id: '$device-$seq',
  device: device,
  seq: seq,
  at: _t0.add(Duration(seconds: seconds)),
  add: add,
  barcode: barcode,
  owner: owner,
);

void main() {
  test('adds full packs and removes the most used one', () {
    final stock = PantryFold.fold(
      [scan(1), scan(2, seconds: 10), scan(3, add: false, seconds: 30)],
      [
        PantryCook(
          id: 'c',
          at: _t0.add(const Duration(seconds: 20)),
          used: const {'111': 0.25},
        ),
      ],
    );
    // The cook opened one pack (0.75 left); "pack empty" removed it.
    expect(stock, {
      '111': [1.0],
    });
  });

  test('never goes negative; removing nothing changes nothing', () {
    final stock = PantryFold.fold([
      scan(1, add: false),
      scan(2, seconds: 10),
      scan(3, add: false, barcode: '222', seconds: 20),
    ], const []);
    expect(stock, {
      '111': [1.0],
    });
  });

  test('a repeat from the same scanner within 3 s is bounce', () {
    final stock = PantryFold.fold([
      scan(1),
      scan(2, seconds: 2),
      scan(3, seconds: 6),
      scan(1, device: 'other', seconds: 1),
    ], const []);
    expect(stock['111'], hasLength(3));
  });

  test('app adds are never bounce', () {
    final stock = PantryFold.fold([
      scan(1, device: 'app-x'),
      scan(2, device: 'app-x', seconds: 1),
    ], const []);
    expect(stock['111'], hasLength(2));
  });

  test('each event id counts once, in any arrival order', () {
    final events = [
      scan(1),
      scan(2, add: false, seconds: 10),
      scan(3, seconds: 20),
      scan(1),
    ];
    final a = PantryFold.fold(events, const []);
    final b = PantryFold.fold(events.reversed, const []);
    expect(a, b);
    expect(a['111'], [1.0]);
  });

  test("ignores another owner's scans", () {
    final stock = PantryFold.fold(
      [
        scan(1, owner: 'Ali'),
        scan(2, owner: 'Simon', barcode: '222'),
        scan(3, barcode: '333'),
      ],
      const [],
      me: 'ali',
    );
    expect(stock.keys, ['111', '333']);
  });

  test('cooks spill into the next pack and an undo cancels one', () {
    final at = _t0.add(const Duration(minutes: 1));
    final cook = PantryCook(id: 'c1', at: at, used: const {'111': 1.5});
    final events = [scan(1), scan(2, seconds: 10)];
    expect(PantryFold.fold(events, [cook]), {
      '111': [0.5],
    });
    final undo = PantryCook(id: 'c1-undo', at: at, undoes: 'c1');
    expect(PantryFold.fold(events, [cook, undo, cook]), {
      '111': [1.0, 1.0],
    });
  });

  test('event JSON round-trips and junk is refused', () {
    final event = scan(7, add: false, owner: 'Ali');
    expect(PantryEvent.tryParse(event.toJson()), event);
    expect(PantryEvent.tryParse({'id': 'x', 'mode': 'eat'}), isNull);
    expect(PantryEvent.tryParse('nope'), isNull);
    final cook = PantryCook(id: 'c', at: _t0, used: const {'1': 0.5});
    expect(PantryCook.tryParse(cook.toJson()), cook);
  });
}
