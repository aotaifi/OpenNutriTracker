import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/add_meal/domain/voice/dictation_service.dart';
import 'package:opennutritracker/features/voice_commands/data/platform_speech_to_text.dart';
import 'package:opennutritracker/features/voice_commands/domain/speech_to_text.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_intent.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_intent_parser.dart';

const _tikka = VoiceRecipeCandidate(id: 'tikka', name: 'Chicken Tikka');
const _porridge = VoiceRecipeCandidate(
  id: 'porridge',
  name: 'Porridge mit Beeren',
  aliases: ['Haferbrei'],
);
const _spaghetti = VoiceRecipeCandidate(
  id: 'spaghetti',
  name: 'Spaghetti und Fleischbällchen',
);
const _chickenCurry = VoiceRecipeCandidate(id: 'cc', name: 'Chicken Curry');
const _lentilCurry = VoiceRecipeCandidate(id: 'lc', name: 'Linsen Curry');

const _recipes = [_tikka, _porridge, _spaghetti, _chickenCurry, _lentilCurry];

VoiceIntent _parse(String t, [List<VoiceRecipeCandidate> recipes = _recipes]) =>
    const VoiceIntentParser().parse(t, recipes);

class _FakeDictation implements DictationService {
  DictationUnavailable? unavailable;
  void Function(DictationResult)? onResult;
  void Function()? onSegmentEnd;
  DictationLanguage? language;
  var stopped = 0;
  var cancelled = 0;

  @override
  Future<void> ensureReady() async {
    if (unavailable != null) {
      throw DictationUnavailableException(unavailable!);
    }
  }

  @override
  Future<void> startSegment({
    required DictationLanguage language,
    required void Function(DictationResult result) onResult,
    required void Function() onSegmentEnd,
  }) async {
    this.language = language;
    this.onResult = onResult;
    this.onSegmentEnd = onSegmentEnd;
  }

  @override
  Future<void> stop() async => stopped++;

  @override
  Future<void> cancel() async => cancelled++;
}

void main() {
  group('log cooked', () {
    test('German with portions after a comma', () {
      final intent = _parse('Heute Chicken Tikka gegessen, zwei Portionen');
      expect(intent, isA<LogCookedIntent>());
      intent as LogCookedIntent;
      expect(intent.recipe.recipe, _tikka);
      expect(intent.recipe.score, 1);
      expect(intent.portions, 2);
      expect(intent.dayOffset, 0);
    });

    test('English with day, slot and numeric portions', () {
      final intent =
          _parse('I had chicken tikka for dinner yesterday, 3 portions')
              as LogCookedIntent;
      expect(intent.recipe.recipe, _tikka);
      expect(intent.portions, 3);
      expect(intent.dayOffset, -1);
      expect(intent.slot, VoiceMealSlot.dinner);
    });

    test('recognizer misspellings still match', () {
      final intent = _parse('Tschicken Tika gekocht') as LogCookedIntent;
      expect(intent.recipe.recipe, _tikka);
      expect(intent.recipe.score, greaterThan(0.8));
      expect(intent.portions, isNull);
    });

    test('a partial name matches when it is unambiguous', () {
      final intent = _parse('das Tikka gegessen') as LogCookedIntent;
      expect(intent.recipe.recipe, _tikka);
    });

    test('aliases match', () {
      final intent =
          _parse('gestern Haferbrei zum Frühstück, eine halbe Portion')
              as LogCookedIntent;
      expect(intent.recipe.recipe, _porridge);
      expect(intent.portions, 0.5);
      expect(intent.dayOffset, -1);
      expect(intent.slot, VoiceMealSlot.breakfast);
    });

    test('"und" inside a recipe name does not split it', () {
      final intent =
          _parse('Spaghetti und Fleischbällchen gegessen') as LogCookedIntent;
      expect(intent.recipe.recipe, _spaghetti);
    });

    test('an ambiguous name is offered with its candidates', () {
      final ambiguous =
          (_parse('Curry gegessen, zwei Portionen') as LogMealsIntent)
                  .meals
                  .single
              as AmbiguousMealItem;
      expect(ambiguous.heard, 'curry');
      expect(
        ambiguous.candidates.map((c) => c.recipe.id),
        unorderedEquals(['cc', 'lc']),
      );
      expect(ambiguous.portions, 2);
      final intent = _parse('Linsencurry gegessen') as LogCookedIntent;
      expect(intent.recipe.recipe, _lentilCurry);
    });

    for (final (text, portions) in [
      ('Chicken Tikka, anderthalb Portionen', 1.5),
      ('eineinhalb Portionen Chicken Tikka', 1.5),
      ('eine halbe Portion Chicken Tikka', 0.5),
      ('halbe Portion Chicken Tikka', 0.5),
      ('drei Portionen Chicken Tikka', 3),
      ('Chicken Tikka 1,5 Portionen', 1.5),
      ('Chicken Tikka, zweieinhalb Portionen', 2.5),
    ]) {
      test('portions in "$text"', () {
        expect((_parse(text) as LogCookedIntent).portions, portions);
      });
    }
  });

  group('log meals', () {
    test('usual breakfast plus a recipe', () {
      final intent =
          _parse('übliches Frühstück und Chicken Tikka') as LogMealsIntent;
      expect(intent.meals, hasLength(2));
      expect(intent.meals[0], const UsualMealItem(VoiceMealSlot.breakfast));
      final second = intent.meals[1] as RecipeMealItem;
      expect(second.match.recipe, _tikka);
      // "Frühstück" belongs to the usual meal, not to the recipe.
      expect(intent.slot, isNull);
    });

    test('a slot said outside the usual meal is the slot of the rest', () {
      final intent =
          _parse('gestern zum Mittagessen, das Übliche und Chicken Tikka')
              as LogMealsIntent;
      expect(intent.slot, VoiceMealSlot.lunch);
      expect(intent.dayOffset, -1);
      expect(intent.meals.first, const UsualMealItem(null));
    });

    test('several recipes with their own portions', () {
      final intent =
          _parse(
                'zwei Portionen Chicken Tikka und eine halbe Portion '
                'Porridge mit Beeren',
              )
              as LogMealsIntent;
      final items = intent.meals.cast<RecipeMealItem>();
      expect(items.map((i) => (i.match.recipe.id, i.portions)), [
        ('tikka', 2),
        ('porridge', 0.5),
      ]);
    });

    test('English "the usual" and a recipe', () {
      final intent =
          _parse('the usual lunch and one portion of chicken tikka')
              as LogMealsIntent;
      expect(intent.meals.first, const UsualMealItem(VoiceMealSlot.lunch));
      expect((intent.meals.last as RecipeMealItem).portions, 1);
    });

    test('an unclear item among clear ones is kept to ask about', () {
      final intent =
          _parse('übliches Frühstück und Curry und Chicken Tikka')
              as LogMealsIntent;
      expect(intent.meals, hasLength(3));
      expect(intent.meals[0], const UsualMealItem(VoiceMealSlot.breakfast));
      expect(intent.meals[1], isA<AmbiguousMealItem>());
      expect((intent.meals[2] as RecipeMealItem).match.recipe, _tikka);
    });

    test('a word like no recipe is kept with no candidates', () {
      final intent = _parse('Chicken Tikka und Wassermelone') as LogMealsIntent;
      final unknown = intent.meals.last as AmbiguousMealItem;
      expect(unknown.heard, 'wassermelone');
      expect(unknown.candidates, isEmpty);
    });

    test('just "das Übliche" is a usual meal without slot', () {
      final intent = _parse('das Übliche') as LogMealsIntent;
      expect(intent.meals.single, const UsualMealItem(null));
    });
  });

  group('suggest', () {
    for (final (text, slot) in [
      ('Was kochen wir heute?', null),
      ('was sollen wir heute Abend essen', VoiceMealSlot.dinner),
      ('Hast du eine Idee fürs Mittagessen?', VoiceMealSlot.lunch),
      ('What should we cook tonight?', VoiceMealSlot.dinner),
      ("what's for dinner", VoiceMealSlot.dinner),
      ('suggest a recipe', null),
    ]) {
      test(text, () {
        final intent = _parse(text);
        expect(intent, isA<SuggestRecipeIntent>());
        expect((intent as SuggestRecipeIntent).slot, slot);
      });
    }
  });

  group('shopping list', () {
    test('a recipe and a free item in German', () {
      final intent =
          _parse('Setz Chicken Tikka und Milch auf die Einkaufsliste')
              as AddToShoppingListIntent;
      expect(intent.recipes.single.recipe, _tikka);
      expect(intent.items, ['milch']);
    });

    test('free items in English', () {
      final intent =
          _parse('add milk, eggs and butter to the shopping list')
              as AddToShoppingListIntent;
      expect(intent.recipes, isEmpty);
      expect(intent.items, ['milk', 'eggs', 'butter']);
    });

    test('ingredients for a recipe', () {
      final intent =
          _parse('die Zutaten für Linsen Curry auf die Einkaufsliste')
              as AddToShoppingListIntent;
      expect(intent.recipes.single.recipe, _lentilCurry);
      expect(intent.items, isEmpty);
    });
  });

  group('foods', () {
    String foods(String t) => (_parse(t) as LogFoodsIntent).foods;

    test('an amount after a comma joins its food', () {
      expect(foods('Banane, 150 Gramm'), 'banane 150 g');
    });

    test('number words, units and fillers', () {
      expect(
        foods('Ich habe heute eine Banane und 200 Gramm Joghurt gegessen'),
        '1 banane, 200 g joghurt',
      );
      expect(foods('zwei Eier und 1,5 Liter Milch'), '2 eier, 1,5 l milch');
      expect(
        foods('I ate a banana and 30 grams of nuts'),
        '1 banana, 30 g of nuts',
      );
    });

    test('halves, trailing and leading amounts, portions', () {
      expect(foods('Ich hatte eine halbe Banane'), '0.5 banane');
      expect(foods('half a banana'), '0.5 banana');
      expect(foods('Eier, zwei'), 'eier 2');
      expect(foods('200 Gramm, Joghurt gegessen'), '200 g joghurt');
      expect(foods('Ich hatte 2 Portionen Reis'), '2 reis');
    });

    test('questions and other commands are not foods', () {
      for (final text in [
        'Wie viele Kalorien hat eine Banane',
        'Stell einen Timer auf 5 Minuten',
        'Ich hatte heute Stress',
      ]) {
        expect(_parse(text, const []), isA<UnknownIntent>(), reason: text);
      }
    });

    test('umlauts are kept for the search', () {
      expect(foods('50 Gramm Käse'), '50 g käse');
    });

    test('day and slot are read', () {
      final intent =
          _parse('gestern zum Frühstück 100 g Haferflocken') as LogFoodsIntent;
      expect(intent.foods, '100 g haferflocken');
      expect(intent.dayOffset, -1);
      expect(intent.slot, VoiceMealSlot.breakfast);
    });

    test('a recipe name without recipes is a food once eaten', () {
      expect(
        (_parse('Chicken Tikka gegessen', const []) as LogFoodsIntent).foods,
        'chicken tikka',
      );
    });
  });

  group('unknown', () {
    test('empty and unrelated transcripts', () {
      expect(_parse(''), isA<UnknownIntent>());
      expect(_parse('   '), isA<UnknownIntent>());
      expect(_parse('Wie wird das Wetter morgen'), isA<UnknownIntent>());
      expect(_parse('Banane Apfel Birne', const []), isA<UnknownIntent>());
    });
  });

  test('similarity prefers the full name', () {
    expect(
      VoiceIntentParser.similarity(['chicken', 'tikka'], ['chicken', 'tikka']),
      1,
    );
    expect(
      VoiceIntentParser.similarity(['chicken', 'tikka'], ['kartoffel']),
      lessThan(0.3),
    );
  });

  group('PlatformSpeechToText', () {
    test('streams transcripts from the dictation service', () async {
      final dictation = _FakeDictation();
      final stt = PlatformSpeechToText(dictation);
      final received = <SpeechTranscript>[];
      final sub = stt.transcripts.listen(received.add);
      await stt.start(languageCode: 'de');
      expect(dictation.language, const DictationLanguage('de'));
      dictation.onResult!(const DictationResult('heute', isFinal: false));
      dictation.onResult!(
        const DictationResult('heute Chicken Tikka', isFinal: true),
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, const [
        SpeechTranscript('heute', isFinal: false),
        SpeechTranscript('heute Chicken Tikka', isFinal: true),
      ]);
      dictation.onSegmentEnd!();
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(2));
      await stt.stop();
      expect(dictation.stopped, 1);
      await sub.cancel();
      await stt.dispose();
      expect(dictation.cancelled, 1);
    });

    test('a segment ending without a final result still ends', () async {
      final dictation = _FakeDictation();
      final stt = PlatformSpeechToText(dictation);
      final received = <SpeechTranscript>[];
      final sub = stt.transcripts.listen(received.add);
      await stt.start(languageCode: 'de');
      dictation.onResult!(const DictationResult('Chicken', isFinal: false));
      dictation.onSegmentEnd!();
      await Future<void>.delayed(Duration.zero);
      expect(received.last, const SpeechTranscript('Chicken', isFinal: true));
      await sub.cancel();
    });

    test('reports a denied permission', () async {
      final dictation = _FakeDictation()
        ..unavailable = DictationUnavailable.permission;
      final stt = PlatformSpeechToText(dictation);
      await expectLater(
        stt.start(languageCode: 'en'),
        throwsA(
          isA<SpeechToTextUnavailableException>().having(
            (e) => e.permissionDenied,
            'permissionDenied',
            isTrue,
          ),
        ),
      );
    });
  });
}
