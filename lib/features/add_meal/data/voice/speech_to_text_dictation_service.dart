import 'package:flutter/foundation.dart';

import 'package:logging/logging.dart';
import 'package:opennutritracker/features/add_meal/domain/voice/dictation_service.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// [DictationService] over the platform recognizer (Android
/// `SpeechRecognizer`, iOS `SFSpeechRecognizer`) via `speech_to_text`.
///
/// Nothing is recorded or sent by the app itself. On iOS recognition is
/// asked to stay on the device, falling back to Apple's servers for a
/// language the device cannot recognize offline. On Android it is the
/// platform's choice: forcing `onDevice` fails outright on the many devices
/// without an offline model for the language.
class SpeechToTextDictationService implements DictationService {
  static final _log = Logger('SpeechToTextDictationService');

  final SpeechToText _speech;

  /// Recognizer locale per language, resolved once per app run.
  final _localeIds = <DictationLanguage, String>{};

  /// Languages iOS refused to recognize on the device.
  final _noOnDevice = <DictationLanguage>{};

  /// Ends the current segment. Cleared once called so that a segment that
  /// reports both an error and `done` ends exactly once.
  void Function()? _endSegment;

  /// Bumped by [stop] and [cancel], so a segment still resolving its locale
  /// when the user stops does not switch the mic on afterwards.
  int _segmentToken = 0;

  SpeechToTextDictationService([SpeechToText? speech])
    : _speech = speech ?? SpeechToText();

  @override
  Future<void> ensureReady() async {
    // `initialize` caches its first answer, and its listeners are public
    // fields, so they are (re)assigned per segment instead of here.
    final bool ready;
    try {
      ready = await _speech.initialize(onError: _onError, onStatus: _onStatus);
    } catch (e, stackTrace) {
      _log.warning('Speech recognizer failed to initialise', e, stackTrace);
      throw const DictationUnavailableException(
        DictationUnavailable.noRecognizer,
      );
    }
    if (ready) return;
    throw DictationUnavailableException(
      await _speech.hasPermission
          ? DictationUnavailable.noRecognizer
          : DictationUnavailable.permission,
    );
  }

  @override
  Future<void> startSegment({
    required DictationLanguage language,
    required void Function(DictationResult result) onResult,
    required void Function() onSegmentEnd,
  }) async {
    final token = ++_segmentToken;
    _endSegment = onSegmentEnd;
    _speech
      ..errorListener = _onError
      ..statusListener = _onStatus;
    final localeId = await _localeIdFor(language);
    if (token != _segmentToken) return;
    Future<void> listen({required bool onDevice}) => _speech.listen(
      onResult: (result) => onResult(
        DictationResult(result.recognizedWords, isFinal: result.finalResult),
      ),
      listenOptions: SpeechListenOptions(
        localeId: localeId,
        onDevice: onDevice,
        partialResults: true,
        listenMode: ListenMode.dictation,
        autoPunctuation: true,
        cancelOnError: true,
        // The platform ends a segment on its own after a pause; these are
        // ceilings, and the session decides when the user is done.
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 5),
      ),
    );
    if (defaultTargetPlatform != TargetPlatform.iOS ||
        _noOnDevice.contains(language)) {
      return listen(onDevice: false);
    }
    try {
      await listen(onDevice: true);
    } on ListenFailedException catch (e) {
      _log.fine('No on-device recognition for ${language.code}: $e');
      _noOnDevice.add(language);
      // The plugin carries on with the refused listen; cancel it without
      // the `done` that follows ending this segment.
      final end = _endSegment;
      _endSegment = null;
      await _speech.cancel();
      if (token != _segmentToken) return;
      _endSegment = end;
      await listen(onDevice: false);
    }
  }

  @override
  Future<void> stop() {
    _segmentToken++;
    return _speech.stop();
  }

  @override
  Future<void> cancel() async {
    _segmentToken++;
    _endSegment = null;
    await _speech.cancel();
  }

  void _onStatus(String status) {
    if (status == SpeechToText.doneStatus) _finishSegment();
  }

  void _onError(SpeechRecognitionError error) {
    // `error_no_match` and `error_speech_timeout` are how a pause with no
    // speech ends a segment; they are not worth more than a debug line.
    _log.fine('Recognizer error: ${error.errorMsg}');
    if (error.permanent) _finishSegment();
  }

  void _finishSegment() {
    final end = _endSegment;
    _endSegment = null;
    end?.call();
  }

  /// The recognizer locale for [language], preferring the region the device
  /// lists for that language ("es_AR" on an Argentine phone) over a
  /// generic one.
  Future<String> _localeIdFor(DictationLanguage language) async {
    final cached = _localeIds[language];
    if (cached != null) return cached;

    var resolved = language.fallbackLocaleId;
    try {
      final available = (await _speech.locales())
          .map((l) => l.localeId.replaceAll('-', '_'))
          .toList();
      // The region the user pairs with this language on the device: a
      // phone set to "English (Germany), Spanish (US)" dictates Spanish as
      // es_US, not es_DE.
      final dispatcher = PlatformDispatcher.instance;
      final country =
          dispatcher.locales
              .where(
                (l) => l.languageCode == language.code && l.countryCode != null,
              )
              .map((l) => l.countryCode)
              .firstOrNull ??
          dispatcher.locale.countryCode;
      final regional = '${language.code}_$country';
      final system = (await _speech.systemLocale())?.localeId.replaceAll(
        '-',
        '_',
      );
      resolved =
          [if (country != null) regional, ?system, language.fallbackLocaleId]
              .where((id) => id.startsWith('${language.code}_'))
              .firstWhere(
                available.contains,
                orElse: () => available.firstWhere(
                  (id) => id.startsWith('${language.code}_'),
                  // Some Android recognizers list no locales at all but still
                  // honour a requested one.
                  orElse: () => resolved,
                ),
              );
    } catch (e) {
      _log.fine('Could not list recognizer locales: $e');
    }
    return _localeIds[language] = resolved;
  }
}
