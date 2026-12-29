import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/voice_commands/domain/speech_to_text.dart';
import 'package:opennutritracker/features/voice_commands/domain/suggest_recipes_usecase.dart';
import 'package:opennutritracker/features/voice_commands/domain/usual_meal_usecase.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_log_entry.dart';
import 'package:opennutritracker/features/voice_commands/presentation/bloc/voice_command_cubit.dart';
import 'package:opennutritracker/features/voice_commands/presentation/voice_command_sheet.dart';
import 'package:opennutritracker/generated/l10n.dart';

import 'voice_test_helpers.dart';

class _FakeSpeech implements SpeechToText {
  final controller = StreamController<SpeechTranscript>.broadcast();
  SpeechToTextUnavailableException? unavailable;

  void say(String text) =>
      controller.add(SpeechTranscript(text, isFinal: true));

  @override
  Stream<SpeechTranscript> get transcripts => controller.stream;

  @override
  Future<void> start({required String languageCode}) async {
    if (unavailable != null) throw unavailable!;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() => controller.close();
}

class _FakeUsualMeals implements UsualMealUseCase {
  final Map<IntakeTypeEntity, List<IntakeEntity>> meals;

  _FakeUsualMeals(this.meals);

  @override
  Future<List<IntakeEntity>> usual(IntakeTypeEntity type) async =>
      meals[type] ?? [];

  @override
  Future<List<List<IntakeEntity>>> learned(IntakeTypeEntity type) async => [];
}

class _FakeSuggestions implements SuggestRecipesUseCase {
  final List<RecipeSuggestion> result;

  _FakeSuggestions(this.result);

  @override
  Future<List<RecipeSuggestion>> suggest() async => result;
}

final _now = DateTime(2026, 12, 28, 19);
final _tikka = recipe('tikka', name: 'Chicken Tikka');
final _chickenCurry = recipe('cc', name: 'Chicken Curry');
final _lentilCurry = recipe('lc', name: 'Linsen Curry', servings: null);
final _breakfast = [intake('Müsli', DateTime(2026, 12, 27, 8))];

class _Harness {
  final speech = _FakeSpeech();
  final logged = <List<IntakeEntity>>[];
  late final VoiceCommandCubit cubit;

  _Harness({
    bool immediate = false,
    List<RecipeSuggestion> suggestions = const [],
    Future<void> Function()? onLog,
  }) {
    cubit = VoiceCommandCubit(
      speech: speech,
      recipes: [_tikka, _chickenCurry, _lentilCurry],
      usualMeals: _FakeUsualMeals({IntakeTypeEntity.breakfast: _breakfast}),
      suggestions: _FakeSuggestions(suggestions),
      log: (intakes) async {
        logged.add(intakes);
        await onLog?.call();
      },
      immediate: immediate,
      defaultType: IntakeTypeEntity.dinner,
      now: () => _now,
    );
  }

  Future<VoiceCommandState> say(String text) async {
    await cubit.listen('de');
    speech.say(text);
    await pumpEventQueue();
    return cubit.state;
  }
}

void main() {
  group('confirmation', () {
    test('a recognized recipe waits for confirmation', () async {
      final h = _Harness();
      final state =
          await h.say('heute Chicken Tikka gegessen, zwei Portionen')
              as VoiceConfirm;
      expect(state.entries, [
        RecipeLogEntry(_tikka, 2, IntakeTypeEntity.dinner),
      ]);
      expect(h.logged, isEmpty);

      await h.cubit.confirm();
      final intake = h.logged.single.single;
      expect(intake.unit, 'serving');
      // Two of two servings: the whole 1000 g recipe.
      expect(intake.amount, 1000);
      expect(intake.type, IntakeTypeEntity.dinner);
      expect(intake.dateTime, _now);
      expect(h.cubit.state, isA<VoiceLogged>());
    });

    test('portions can be changed and items removed before logging', () async {
      final h = _Harness();
      await h.say('übliches Frühstück und Chicken Tikka');
      h.cubit.setPortions(1, 0.5);
      await h.cubit.confirm();
      final logged = h.logged.single;
      expect(logged.map((i) => (i.meal.name, i.type)), [
        ('Müsli', IntakeTypeEntity.breakfast),
        ('Chicken Tikka', IntakeTypeEntity.dinner),
      ]);
      expect(logged.last.amount, 250);

      final again = _Harness();
      await again.say('übliches Frühstück und Chicken Tikka');
      again.cubit.remove(0);
      await again.cubit.confirm();
      expect(again.logged.single.single.meal.name, 'Chicken Tikka');
    });

    test('a slot named for the recipes applies to them all', () async {
      final h = _Harness();
      final state =
          await h.say('zum Frühstück Chicken Tikka und Linsen Curry')
              as VoiceConfirm;
      expect(state.entries.map((e) => e.type), [
        IntakeTypeEntity.breakfast,
        IntakeTypeEntity.breakfast,
      ]);
    });

    test('a second tap while logging logs nothing more', () async {
      final release = Completer<void>();
      final h = _Harness(onLog: () => release.future);
      await h.say('Chicken Tikka gegessen');
      final first = h.cubit.confirm();
      await h.cubit.confirm();
      release.complete();
      await first;
      expect(h.logged, hasLength(1));
    });

    test('yesterday is logged to yesterday', () async {
      final h = _Harness(immediate: true);
      await h.say('gestern Linsen Curry gegessen, anderthalb Portionen');
      final intake = h.logged.single.single;
      expect(intake.dateTime, DateTime(2026, 12, 27, 19));
      // No servings count: a portion is the whole recipe.
      expect(intake.unit, 'g');
      expect(intake.amount, 1500);
    });
  });

  group('immediate', () {
    test('logs without asking', () async {
      final h = _Harness(immediate: true);
      final state = await h.say('übliches Frühstück und Chicken Tikka');
      expect(state, isA<VoiceLogged>());
      expect(h.logged.single, hasLength(2));
      expect((state as VoiceLogged).intakes, h.logged.single);
    });

    test(
      'still asks when a recipe is unclear, and logs after the pick',
      () async {
        final h = _Harness(immediate: true);
        final state = await h.say('Curry gegessen') as VoiceConfirm;
        expect(h.logged, isEmpty);
        expect(state.canLog, isFalse);
        final unresolved = state.entries.single as UnresolvedLogEntry;
        expect(
          unresolved.candidates,
          unorderedEquals([_chickenCurry, _lentilCurry]),
        );

        h.cubit.pick(0, _lentilCurry);
        expect((h.cubit.state as VoiceConfirm).canLog, isTrue);
        await h.cubit.confirm();
        expect(h.logged.single.single.meal.name, 'Linsen Curry');
      },
    );

    test('still asks when the usual meal is unknown', () async {
      final h = _Harness(immediate: true);
      final state =
          await h.say('übliches Mittagessen und Chicken Tikka') as VoiceConfirm;
      expect(h.logged, isEmpty);
      expect(state.canLog, isTrue);
      await h.cubit.confirm();
      expect(h.logged.single.single.meal.name, 'Chicken Tikka');
    });
  });

  test('suggestions can be logged, to the meal asked about', () async {
    final suggestion = RecipeSuggestion(recipe: _tikka, kcalPerPortion: 500);
    final h = _Harness(suggestions: [suggestion]);
    expect(
      await h.say('Was kochen wir heute Mittag?'),
      VoiceSuggestions([suggestion], IntakeTypeEntity.lunch),
    );
    await h.cubit.logRecipe(_tikka);
    expect(
      (h.cubit.state as VoiceConfirm).entries.single,
      RecipeLogEntry(_tikka, 1, IntakeTypeEntity.lunch),
    );
  });

  test('shopping list command names its recipes', () async {
    final h = _Harness();
    expect(
      await h.say('Chicken Tikka und Milch auf die Einkaufsliste'),
      VoiceShoppingList([_tikka], const ['milch']),
    );
  });

  test('foods go to the food search, for the day and meal said', () async {
    final h = _Harness();
    expect(
      await h.say('gestern abend Banane, 150 Gramm'),
      VoiceFoods(
        'banane 150 g',
        DateTime(2026, 12, 27, 19),
        IntakeTypeEntity.dinner,
      ),
    );
    expect(h.logged, isEmpty);
  });

  test('nothing heard and unknown commands', () async {
    final h = _Harness();
    expect(await h.say(''), const VoiceNotUnderstood(''));
    expect(
      await h.say('wie wird das Wetter'),
      const VoiceNotUnderstood('wie wird das Wetter'),
    );
  });

  test('a denied permission is reported', () async {
    final h = _Harness();
    h.speech.unavailable = const SpeechToTextUnavailableException(
      permissionDenied: true,
    );
    await h.cubit.listen('de');
    expect(h.cubit.state, const VoiceUnavailable(permissionDenied: true));
  });

  group('sheet', () {
    Future<_Harness> pumpSheet(
      WidgetTester tester,
      String command, {
      List<List<IntakeEntity>>? undone,
    }) async {
      final h = _Harness();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          localizationsDelegates: const [
            S.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: S.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(
                  context: context,
                  builder: (_) => VoiceCommandSheet(
                    cubit: h.cubit,
                    undo: (intakes) async => undone?.add(intakes),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => h.say(command));
      await tester.pumpAndSettle();
      return h;
    }

    testWidgets('confirm card logs and offers undo', (tester) async {
      final undone = <List<IntakeEntity>>[];
      final h = await pumpSheet(
        tester,
        'Chicken Tikka gegessen, zwei Portionen',
        undone: undone,
      );
      expect(
        find.text('Chicken Tikka, 2 Portionen – eintragen?'),
        findsOneWidget,
      );
      await tester.tap(find.text('Eintragen'));
      await tester.pumpAndSettle();
      expect(h.logged, hasLength(1));
      expect(find.text('1 Eintrag eingetragen'), findsOneWidget);
      await tester.tap(find.text('Rückgängig'));
      expect(undone.single, h.logged.single);
    });

    testWidgets('an unclear name shows candidates to pick', (tester) async {
      final h = await pumpSheet(tester, 'Curry gegessen');
      expect(
        find.text('Welches Rezept meinst du mit „curry“?'),
        findsOneWidget,
      );
      await tester.tap(find.text('Linsen Curry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eintragen'));
      await tester.pumpAndSettle();
      expect(h.logged.single.single.meal.name, 'Linsen Curry');
    });

    testWidgets('cancel logs nothing', (tester) async {
      final h = await pumpSheet(tester, 'Chicken Tikka gegessen');
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(h.logged, isEmpty);
      expect(find.text('Eintragen'), findsNothing);
    });
  });
}
