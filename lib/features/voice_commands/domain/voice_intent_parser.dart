import 'dart:math' as math;

import 'package:opennutritracker/features/voice_commands/domain/voice_intent.dart';

/// Placeholder for a later on-device language model (e.g. Whisper for
/// speech plus a small Gemma/Qwen via flutter_gemma) for transcripts the
/// rules in [VoiceIntentParser] return as [UnknownIntent]. No model package
/// is part of the app yet.
abstract interface class LlmIntentParser {
  Future<VoiceIntent> parse(
    String transcript,
    List<VoiceRecipeCandidate> recipes,
  );
}

/// Rule-based German/English intent parser.
///
/// Recipe names are matched fuzzily, word by word, so recognizer spellings
/// ("Tschicken Tikka") and partial names ("das Tikka") still resolve; a
/// match that fits two recipes equally well is dropped rather than
/// guessed.
class VoiceIntentParser {
  /// Minimum [RecipeMatch.score] to accept a recipe.
  final double threshold;

  /// Minimum score to offer a recipe as a candidate when none is accepted.
  final double candidateThreshold;

  const VoiceIntentParser({
    this.threshold = 0.7,
    this.candidateThreshold = 0.4,
  });

  VoiceIntent parse(String transcript, List<VoiceRecipeCandidate> recipes) {
    final text = _normalize(transcript);
    if (text.isEmpty) return UnknownIntent(transcript);
    final folded = _fold(text);
    final day = _dayOffset(folded);
    final slot = _slotOf(folded);

    if (_suggest.hasMatch(folded)) {
      return SuggestRecipeIntent(transcript, slot: slot, dayOffset: day);
    }

    // Protect whole recipe names first, so an "und" inside a name
    // ("Spaghetti und Fleischbällchen") does not split it.
    final protected = _protectNames(folded, recipes);

    if (_shopping.hasMatch(folded)) {
      final stripped = protected.text.replaceAll(_shoppingPhrases, ' ');
      final matches = <RecipeMatch>[];
      final items = <String>[];
      for (final segment in _segments(stripped)) {
        final words = _contentWords(segment);
        if (words.isEmpty) continue;
        final match = _matchSegment(words, recipes, protected.names).match;
        if (match != null) {
          matches.add(match);
        } else {
          items.add(words.join(' '));
        }
      }
      if (matches.isEmpty && items.isEmpty) return UnknownIntent(transcript);
      return AddToShoppingListIntent(
        transcript,
        recipes: matches,
        items: items,
      );
    }

    final meals = <VoiceMealItem>[];
    double? pendingPortions;
    VoiceMealSlot? mealSlot;
    for (final segment in _segments(protected.text)) {
      final (portions, rest) = _portions(segment);
      final usual = _usual.firstMatch(rest);
      if (usual != null) {
        meals.add(UsualMealItem(_slotOf(rest)));
        continue;
      }
      mealSlot ??= _slotOf(rest);
      final words = _contentWords(rest);
      if (words.isEmpty) {
        if (portions == null) continue;
        // "..., zwei Portionen" belongs to the recipe before it.
        final last = meals.isEmpty ? null : meals.last;
        if (last is RecipeMealItem && last.portions == null) {
          meals.last = RecipeMealItem(last.match, portions: portions);
        } else if (last is AmbiguousMealItem && last.portions == null) {
          meals.last = AmbiguousMealItem(
            last.heard,
            last.candidates,
            portions: portions,
          );
        } else {
          pendingPortions = portions;
        }
        continue;
      }
      final (:match, :candidates) = _matchSegment(
        words,
        recipes,
        protected.names,
      );
      final amount = portions ?? pendingPortions;
      pendingPortions = null;
      meals.add(
        match != null
            ? RecipeMealItem(match, portions: amount)
            : AmbiguousMealItem(words.join(' '), candidates, portions: amount),
      );
    }
    // Words that resemble no recipe at all are foods, when something says
    // so (an amount or "gegessen"), or not a meal command.
    if (meals.every((m) => m is AmbiguousMealItem && m.candidates.isEmpty)) {
      final foods = _eaten.hasMatch(folded) && !_notFood.hasMatch(folded)
          ? _foodText(transcript)
          : '';
      if (foods.isEmpty) return UnknownIntent(transcript);
      return LogFoodsIntent(
        transcript,
        foods: foods,
        dayOffset: day,
        slot: slot,
      );
    }
    if (meals.length == 1 && meals.single is RecipeMealItem) {
      final item = meals.single as RecipeMealItem;
      return LogCookedIntent(
        transcript,
        recipe: item.match,
        portions: item.portions,
        dayOffset: day,
        slot: slot,
      );
    }
    return LogMealsIntent(
      transcript,
      meals: meals,
      dayOffset: day,
      slot: mealSlot,
    );
  }

  // --- Text helpers -------------------------------------------------------

  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[!?;:"„“”()]|\.(?!\d)'), ' , ')
      // A comma between digits is a decimal one ("1,5 Portionen").
      .replaceAll(RegExp(r'(?<!\d),|,(?!\d)'), ' , ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Lower case without umlauts, for comparisons.
  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll('ä', 'ae')
      .replaceAll('ö', 'oe')
      .replaceAll('ü', 'ue')
      .replaceAll('ß', 'ss')
      .replaceAll(RegExp(r'[éèê]'), 'e')
      .replaceAll(RegExp(r"[’']"), '');

  static List<String> _words(String s) => _fold(
    s,
  ).split(RegExp(r'[^a-z0-9§]+')).where((w) => w.isNotEmpty).toList();

  static final _separators = RegExp(
    r'\s*(?:(?<!\d),|,(?!\d)|\bund\b|\band\b|\bsowie\b|\bplus\b|&)\s*',
  );

  static List<String> _segments(String text) => text
      .split(_separators)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  // --- Keywords (on folded text) -------------------------------------------

  static final _suggest = RegExp(
    // A question starting with "was" that ends in cooking or eating:
    // "was kochen wir", "was sollen wir heute abend essen".
    r'^(?:und |also |hey |sag mal )?was (?:[a-z]+ ){0,4}?'
    r'(?:kochen|koche|essen|esse|machen|mache)\b'
    r'|\bwas gibt(?:s| es)\b'
    r'|\b(?:vorschlag|vorschlaege|idee|ideen)\b'
    r'|\bschlag\b.*\bvor\b'
    r'|\bwhat (?:should|shall|can|could) (?:we|i) (?:cook|eat|make|have)\b'
    r'|\bwhats for\b|\bwhat is for\b'
    r'|\b(?:suggest|recommend)\w*\b',
  );

  static final _shopping = RegExp(
    r'einkaufsliste|einkaufszettel|\bauf die liste\b|\bzur liste\b'
    r'|shopping list|grocery list|\bto the list\b|\bon the list\b',
  );

  static final _shoppingPhrases = RegExp(
    r'\b(?:setz|setze|schreib|schreibe|pack|packe|fueg|fuege|tu|tue|'
    r'add|put|bitte|please|noch|hinzu|drauf|auf|die|der|den|zur|zum|'
    r'zu|to|on|onto|the|my|meine|meiner|einkaufsliste|einkaufszettel|'
    r'liste|shopping|grocery|list|zutaten|ingredients|fuer|for|von|of)\b',
  );

  static final _usual = RegExp(
    r'\b(?:uebliche[snrm]?|normale[snrm]?|usual|wie immer|same as always)\b',
  );

  static const _fillers = {
    'heute', 'gestern', 'vorgestern', 'today', 'yesterday', 'tonight', //
    'ich', 'wir', 'habe', 'hab', 'haben', 'hatte', 'hatten', 'gegessen',
    'gekocht', 'essen', 'esse', 'gefruehstueckt', 'trag', 'ein',
    'eintragen', 'bitte', 'noch', 'auch', 'mal', 'gerade', 'eben',
    'zum', 'zu', 'als', 'das', 'die', 'der', 'den', 'dem', 'des', 'mein',
    'meine', 'unser', 'unsere', 'i', 'we', 'ate', 'eaten', 'had', 'have',
    'cooked', 'log', 'logged', 'please', 'just', 'also', 'the', 'a', 'an',
    'my', 'our', 'for', 'as', 'some', 'morgens', 'mittags', 'abends',
    'fruehstueck', 'mittagessen', 'mittag', 'abendessen', 'abendbrot',
    'abend', 'breakfast', 'lunch', 'dinner', 'supper', 'snack',
    'zwischendurch', 'jetzt', 'now',
  };

  static int _dayOffset(String folded) {
    if (RegExp(r'\bvorgestern\b').hasMatch(folded)) return -2;
    if (RegExp(r'\b(?:gestern|yesterday)\b').hasMatch(folded)) return -1;
    return 0;
  }

  static VoiceMealSlot? _slotOf(String folded) {
    if (RegExp(r'fruehstueck|breakfast|\bmorgens\b').hasMatch(folded)) {
      return VoiceMealSlot.breakfast;
    }
    if (RegExp(r'mittag|\blunch\b').hasMatch(folded)) {
      return VoiceMealSlot.lunch;
    }
    if (RegExp(r'abend|\bdinner\b|\bsupper\b|\btonight\b').hasMatch(folded)) {
      return VoiceMealSlot.dinner;
    }
    if (RegExp(r'\bsnack|zwischendurch').hasMatch(folded)) {
      return VoiceMealSlot.snack;
    }
    return null;
  }

  static const _numbers = {
    'ein': 1.0, 'eine': 1.0, 'einen': 1.0, 'einer': 1.0, 'eins': 1.0, //
    'one': 1.0, 'a': 1.0, 'an': 1.0, 'zwei': 2.0, 'two': 2.0,
    'drei': 3.0, 'three': 3.0, 'vier': 4.0, 'four': 4.0, 'fuenf': 5.0,
    'five': 5.0, 'sechs': 6.0, 'six': 6.0, 'sieben': 7.0, 'seven': 7.0,
    'acht': 8.0, 'eight': 8.0, 'neun': 9.0, 'nine': 9.0, 'zehn': 10.0,
    'ten': 10.0, 'halbe': 0.5, 'halb': 0.5, 'half': 0.5,
    'anderthalb': 1.5, 'eineinhalb': 1.5, 'zweieinhalb': 2.5,
    'doppelte': 2.0, 'double': 2.0,
  };

  static final _portionPattern = RegExp(
    r'\b(?:(?:eine|ein|a)\s+)?(\d+(?:[.,]\d+)?|[a-z]+)\s+(?:a\s+)?'
    r'(?:portion|portionen|portions|serving|servings|teller|plates?)\b',
  );

  /// Pulls "zwei Portionen" / "2 portions" / "eine halbe Portion" out of
  /// [segment]. Returns the amount (or null) and the rest of the text.
  static (double?, String) _portions(String segment) {
    final m = _portionPattern.firstMatch(segment);
    if (m == null) return (null, segment);
    final word = m.group(1)!;
    final value = double.tryParse(word.replaceAll(',', '.')) ?? _numbers[word];
    if (value == null || value <= 0) return (null, segment);
    return (value, segment.replaceRange(m.start, m.end, ' ').trim());
  }

  static List<String> _contentWords(String segment) =>
      _words(segment).where((w) => !_fillers.contains(w)).toList();

  // --- Free foods ------------------------------------------------------------

  /// An amount or an eating verb: what tells a food from small talk.
  static final _eaten = RegExp(
    r'\b(?:gegessen|gefruehstueckt|getrunken|ate|eaten|drank)\b'
    r'|\d|\b(?:zwei|drei|vier|fuenf|halbe|two|three|half)\b'
    r'|\b(?:ein|eine|einen|one)\s+[a-z]',
  );

  /// Questions and other commands that happen to contain an amount.
  static final _notFood = RegExp(
    r'^(?:wie|was|wann|wo|warum|welche\w*|how|what|when|where|why|which)\b'
    r'|\b(?:timer|wecker|erinner\w*|remind\w*|minuten?|stunden?|minutes?|'
    r'hours?|kalorien|calories)\b',
  );

  /// Words a portion count brings along ("2 Portionen Reis" is "2 reis").
  static const _portionWords = {
    'portion', 'portionen', 'portions', 'serving', 'servings', 'teller', //
    'plate', 'plates',
  };

  static const _units = {
    'g': 'g', 'gr': 'g', 'gramm': 'g', 'gram': 'g', 'grams': 'g', //
    'kg': 'kg', 'kilo': 'kg', 'kilogramm': 'kg', 'kilogram': 'kg',
    'kilograms': 'kg', 'ml': 'ml', 'milliliter': 'ml', 'millilitre': 'ml',
    'milliliters': 'ml', 'millilitres': 'ml', 'l': 'l', 'liter': 'l',
    'litre': 'l', 'liters': 'l', 'litres': 'l',
  };

  static final _amountOnly = RegExp(r'^\d+(?:[.,]\d+)?(?: (?:g|kg|ml|l))?$');

  /// [transcript] as input for `parseMealText`: one item per segment,
  /// fillers dropped, number words as digits and unit words as symbols.
  /// A segment that is only an amount ("Banane, 150 Gramm") joins the food
  /// before it. Keeps umlauts, which the food search needs.
  static String _foodText(String transcript) {
    final items = <String>[];
    // An amount said before its food ("200 Gramm, Joghurt").
    String? pending;
    for (final segment in _segments(_normalize(transcript))) {
      final words = segment
          // "eine halbe Banane", "half a banana": one number, not two.
          .replaceAll(RegExp(r'\b(?:eine?n?|a) (?:halbe?|half)\b'), '0.5')
          .replaceAll(RegExp(r'\bhalf an?\b'), '0.5')
          .split(' ');
      final kept = <String>[];
      for (final (i, word) in words.indexed) {
        final folded = _fold(word);
        final number = _numbers[folded];
        final next = i + 1 < words.length ? _fold(words[i + 1]) : null;
        if (number != null && !_fillers.contains(next ?? folded)) {
          kept.add(number % 1 == 0 ? '${number.toInt()}' : '$number');
        } else if (_units[folded] case final unit?) {
          kept.add(unit);
        } else if (!_fillers.contains(folded) &&
            !_portionWords.contains(folded) &&
            _words(word).isNotEmpty) {
          kept.add(word);
        }
      }
      var text = kept.join(' ');
      if (text.isEmpty) continue;
      if (_amountOnly.hasMatch(text)) {
        if (items.isNotEmpty) {
          items.last = '${items.last} $text';
        } else {
          pending = text;
        }
        continue;
      }
      if (pending != null) {
        text = '$pending $text';
        pending = null;
      }
      items.add(text);
    }
    return items.join(', ');
  }

  // --- Recipe matching ------------------------------------------------------

  static String _token(int i) => '§r$i§';

  /// Replaces recipe names that occur verbatim with placeholder tokens.
  static ({String text, Map<String, int> names}) _protectNames(
    String folded,
    List<VoiceRecipeCandidate> recipes,
  ) {
    final spoken = <(String, int)>[
      for (final (i, r) in recipes.indexed)
        for (final name in [r.name, ...r.aliases])
          if (_words(name).isNotEmpty) (_words(name).join(' '), i),
    ]..sort((a, b) => b.$1.length.compareTo(a.$1.length));
    // Same words as [_words], but with the separators kept.
    var text =
        ' ${folded.replaceAll(RegExp(r'[^a-z0-9,.&§ ]'), ' ').replaceAll(RegExp(r'\s+'), ' ')} ';
    final names = <String, int>{};
    for (final (name, index) in spoken) {
      final pattern = RegExp('(?<=[ ,])${RegExp.escape(name)}(?=[ ,])');
      if (!pattern.hasMatch(text)) continue;
      final token = _token(index);
      names[token] = index;
      text = text.replaceAll(pattern, token);
    }
    return (text: text.trim(), names: names);
  }

  /// The recipe [words] name, or null with the closest [candidates] when
  /// no recipe fits confidently.
  ({RecipeMatch? match, List<RecipeMatch> candidates}) _matchSegment(
    List<String> words,
    List<VoiceRecipeCandidate> recipes,
    Map<String, int> protectedNames,
  ) {
    for (final w in words) {
      final index = protectedNames[w];
      if (index != null) {
        return (
          match: RecipeMatch(recipe: recipes[index], score: 1),
          candidates: const [],
        );
      }
    }
    final plain = words.where((w) => !w.contains('§')).toList();
    if (plain.isEmpty) return (match: null, candidates: const []);
    final scored = [
      for (final recipe in recipes)
        RecipeMatch(
          recipe: recipe,
          score: [
            recipe.name,
            ...recipe.aliases,
          ].map((name) => similarity(_words(name), plain)).fold(0.0, math.max),
        ),
    ]..sort((a, b) => b.score.compareTo(a.score));
    final best = scored.firstOrNull;
    final second = scored.length > 1 ? scored[1].score : 0.0;
    // Two recipes fitting about equally is not confident either: better to
    // ask than to log the wrong one.
    if (best != null &&
        best.score >= threshold &&
        (best.score >= 0.95 || best.score - second >= 0.05)) {
      return (match: best, candidates: const []);
    }
    return (
      match: null,
      candidates: scored
          .where((m) => m.score >= candidateThreshold)
          .take(3)
          .toList(),
    );
  }

  /// How well the [heard] words name a recipe called [name] (0..1):
  /// mostly how much of the name was heard, partly how much of what was
  /// heard belongs to the name. Words match fuzzily (edit distance).
  static double similarity(List<String> name, List<String> heard) {
    if (name.isEmpty || heard.isEmpty) return 0;
    double best(String w, List<String> others) =>
        others.map((o) => _wordSimilarity(w, o)).fold(0.0, math.max);
    const strong = 0.75;
    final nameScores = [for (final n in name) best(n, heard)];
    final coverage =
        nameScores
            .map((s) => s >= strong ? s : 0.0)
            .fold(0.0, (a, b) => a + b) /
        name.length;
    final precision =
        heard.where((h) => best(h, name) >= strong).length / heard.length;
    var score = 0.7 * coverage + 0.3 * precision;
    // Everything heard is part of the name and at least half the name was
    // said ("Tikka" for "Chicken Tikka").
    if (precision == 1 && coverage >= 0.5 * strong) {
      score = math.max(score, 0.72);
    }
    // Run-together or split words ("chickentikka").
    final joined = _wordSimilarity(name.join(), heard.join());
    return math.max(score, joined >= 0.85 ? joined : 0);
  }

  static double _wordSimilarity(String a, String b) {
    if (a == b) return 1;
    final longest = math.max(a.length, b.length);
    if (longest == 0) return 1;
    return 1 - _levenshtein(a, b) / longest;
  }

  static int _levenshtein(String a, String b) {
    var previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0)..[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        current[j] = math.min(
          math.min(current[j - 1] + 1, previous[j] + 1),
          previous[j - 1] + cost,
        );
      }
      previous = current;
    }
    return previous[b.length];
  }
}
