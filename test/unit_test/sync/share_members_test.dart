import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';

void main() {
  group('ShareMembers', () {
    const members = ShareMembers(names: ['Ali', 'Simon']);

    test('defaults to Mon/Wed/Fri for the first person, Tue/Thu/Sat for the '
        'second and a free Sunday', () {
      expect(
        [for (var d = 1; d <= 7; d++) members.cookOf(d)],
        ['Ali', 'Simon', 'Ali', 'Simon', 'Ali', 'Simon', null],
      );
      expect(members.isMyDay(DateTime.monday), isTrue);
      expect(members.isMyDay(DateTime.tuesday), isFalse);
      expect(members.isMyDay(DateTime.sunday), isFalse);
      expect(members.copyWith(me: 1).isMyDay(DateTime.tuesday), isTrue);
    });

    test('round-trips an edited assignment through JSON', () {
      final edited = members.copyWith(me: 1, cooks: {1: 1, 7: 0});
      expect(ShareMembers.fromJson(edited.toJson()), edited);
    });

    test('reads unusable values as the defaults', () {
      expect(
        ShareMembers.fromJson({
          'names': ['only one'],
          'me': 5,
          'cooks': {'9': 0, '2': 3, '3': 1},
        }),
        const ShareMembers(cooks: {3: 1}),
      );
      expect(ShareMembers.fromJson({}), const ShareMembers());
    });

    test('is complete only with both names', () {
      expect(members.isComplete, isTrue);
      expect(const ShareMembers(names: ['Ali', ' ']).isComplete, isFalse);
    });
  });
}
