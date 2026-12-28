import 'dart:async';

import 'package:opennutritracker/features/add_meal/domain/voice/dictation_service.dart';
import 'package:opennutritracker/features/voice_commands/domain/speech_to_text.dart';

/// Placeholder [SpeechToText] on the platform recognizer the app already
/// uses for meal dictation (via [DictationService], `speech_to_text`), so
/// no new speech package is needed yet. One start = one recognizer
/// segment; the session ends when the platform detects a pause.
///
/// To be replaced (or complemented) by an on-device model later.
class PlatformSpeechToText implements SpeechToText {
  final DictationService _dictation;
  final _controller = StreamController<SpeechTranscript>.broadcast();

  PlatformSpeechToText(this._dictation);

  @override
  Stream<SpeechTranscript> get transcripts => _controller.stream;

  @override
  Future<void> start({required String languageCode}) async {
    try {
      await _dictation.ensureReady();
    } on DictationUnavailableException catch (e) {
      throw SpeechToTextUnavailableException(
        permissionDenied: e.reason == DictationUnavailable.permission,
      );
    }
    await _dictation.startSegment(
      language: DictationLanguage(languageCode),
      onResult: (result) {
        if (_controller.isClosed) return;
        _controller.add(
          SpeechTranscript(result.words, isFinal: result.isFinal),
        );
      },
      onSegmentEnd: () {},
    );
  }

  @override
  Future<void> stop() => _dictation.stop();

  @override
  Future<void> dispose() async {
    await _dictation.cancel();
    await _controller.close();
  }
}
