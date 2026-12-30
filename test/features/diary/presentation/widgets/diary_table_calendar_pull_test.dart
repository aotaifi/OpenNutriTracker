import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/diary/presentation/widgets/diary_table_calendar.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// The calendar fills the top of the diary, which is where a pull starts.
void main() {
  testWidgets('pulling down on the calendar refreshes the page', (
    tester,
  ) async {
    var refreshes = 0;
    final day = DateTime(2026, 12, 30);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: Scaffold(
          body: RefreshIndicator(
            onRefresh: () async => refreshes++,
            child: ListView(
              children: [
                DiaryTableCalendar(
                  trackedDaysMap: const {},
                  daysWithEntries: const {},
                  onDateSelected: (_, _) {},
                  calendarDurationDays: const Duration(days: 900),
                  currentDate: day,
                  selectedDate: day,
                  focusedDate: day,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.fling(find.byType(PageView), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });
}
