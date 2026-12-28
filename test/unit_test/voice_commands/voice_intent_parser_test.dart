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
    const VoiceIntentParser().parseSync(t, recipes);

class _FakeLlm implements LlmIntentParser {
  bool available = true;
  int calls = 0;

  @override
  Future<bool> get isAvailable async => available;

  @override
  Future<VoiceIntent> parse(
    String transcript,
    List<VoiceRecipeCandidate> recipes,
  ) async {
    calls++;
    return SuggestRecipeIntent(transcript);
  }
}

class _FakeDictation implements DictationService {
  DictationUnavailable? unavailable;
  void Function(DictationResult)? onResult;
  void Function()? onEnd;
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
    onEnd = onSegmentEnd;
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

    test('an ambiguous name is not guessed', () {
      expect(_parse('Curry gegessen'), isA<UnknownIntent>());
      final intent = _parse('Linsencurry gegessen') as LogCookedIntent;
      expect(intent.recipe.recipe, _lentilCurry);
    });
  });

  group('log meals', () {
    test('usual breakfast plus a recipe', () {
      final intent =
          _parse('übliches Frühstück und Chicken Tikka') as LogMealsIntent;
      expect(intent.meals, hasLength(2));
      expect(intent.meals[0], const UsualMealItem(VoiceMealSlot.breakfast));
      final second = intent.meals[1] as RecipeMealItem;
      expect(second.match.recipe, _tikka);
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

  group('unknown', () {
    test('empty and unrelated transcripts', () {
      expect(_parse(''), isA<UnknownIntent>());
      expect(_parse('   '), isA<UnknownIntent>());
      expect(_parse('Wie wird das Wetter morgen'), isA<UnknownIntent>());
      expect(_parse('Chicken Tikka gegessen', const []), isA<UnknownIntent>());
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

  group('FallbackIntentParser', () {
    test('asks the model only for unknown transcripts', () async {
      final llm = _FakeLlm();
      final parser = FallbackIntentParser(
        const VoiceIntentParser(),
        fallback: llm,
      );
      expect(
        await parser.parse('Chicken Tikka gegessen', _recipes),
        isA<LogCookedIntent>(),
      );
      expect(llm.calls, 0);
      expect(
        await parser.parse('irgendwas', _recipes),
        isA<SuggestRecipeIntent>(),
      );
      expect(llm.calls, 1);
      llm.available = false;
      expect(await parser.parse('irgendwas', _recipes), isA<UnknownIntent>());
    });
  });

  group('PlatformSpeechToText', () {
    test('streams transcripts from the dictation service', () async {
      final dictation = _FakeDictation();
      final stt = PlatformSpeechToText(dictation);
      final received = <SpeechTranscript>[];
      final sub = stt.transcripts.listen(received.add);
      await stt.start(languageCode: 'de');
      expect(stt.isListening, isTrue);
      expect(dictation.language, const DictationLanguage('de'));
      dictation.onResult!(const DictationResult('heute', isFinal: false));
      dictation.onResult!(
        const DictationResult('heute Chicken Tikka', isFinal: true),
      );
      dictation.onEnd!();
      await Future<void>.delayed(Duration.zero);
      expect(received, const [
        SpeechTranscript('heute', isFinal: false),
        SpeechTranscript('heute Chicken Tikka', isFinal: true),
      ]);
      expect(stt.isListening, isFalse);
      await stt.stop();
      expect(dictation.stopped, 1);
      await sub.cancel();
      await stt.dispose();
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
      expect(stt.isListening, isFalse);
    });
  });
}
