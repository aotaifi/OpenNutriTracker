import 'package:equatable/equatable.dart';

/// The two people sharing the week plan, as set on this device.
class ShareMembers extends Equatable {
  /// Mon/Wed/Fri for the first person, Tue/Thu/Sat for the second; Sunday
  /// is free.
  static const defaultCooks = {1: 0, 3: 0, 5: 0, 2: 1, 4: 1, 6: 1};

  /// Exactly two names.
  final List<String> names;

  /// Index into [names] of the person using this device.
  final int me;

  /// ISO weekday (1 = Monday) to index into [names]. A day without an
  /// entry belongs to nobody and is not planned.
  final Map<int, int> cooks;

  const ShareMembers({
    this.names = const ['', ''],
    this.me = 0,
    this.cooks = defaultCooks,
  });

  String get myName => names[me];

  bool get isComplete => names.every((n) => n.trim().isNotEmpty);

  String? cookOf(int weekday) {
    final index = cooks[weekday];
    return index == null ? null : names[index];
  }

  bool isMyDay(int weekday) => cooks[weekday] == me;

  ShareMembers copyWith({List<String>? names, int? me, Map<int, int>? cooks}) =>
      ShareMembers(
        names: names ?? this.names,
        me: me ?? this.me,
        cooks: cooks ?? this.cooks,
      );

  Map<String, dynamic> toJson() => {
    'names': names,
    'me': me,
    'cooks': {for (final e in cooks.entries) '${e.key}': e.value},
  };

  /// Falls back to the defaults for anything unreadable: these are this
  /// device's own settings, so there is nothing better to recover.
  factory ShareMembers.fromJson(Map<String, dynamic> json) {
    final names = json['names'];
    final me = json['me'];
    final cooks = json['cooks'];
    return ShareMembers(
      names:
          names is List && names.length == 2 && names.every((n) => n is String)
          ? List<String>.from(names)
          : const ['', ''],
      me: me == 1 ? 1 : 0,
      cooks: cooks is Map<String, dynamic>
          ? {
              for (final e in cooks.entries)
                if (int.tryParse(e.key) case final day?
                    when day >= 1 && day <= 7 && (e.value == 0 || e.value == 1))
                  day: e.value as int,
            }
          : defaultCooks,
    );
  }

  @override
  List<Object?> get props => [names, me, cooks];
}
