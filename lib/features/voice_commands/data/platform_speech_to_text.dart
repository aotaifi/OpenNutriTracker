import 'dart:async';

import 'package:opennutritracker/features/add_meal/domain/voice/dictation_service.dart';
import 'package:opennutritracker/features/voice_commands/domain/speech_to_text.dart';

/// [SpeechToText] on the platform recognizer the app already uses for meal
/// dictation (via [DictationService], `speech_to_text`). One start = one
/// recognizer segment; the session ends when the platform detects a pause.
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
    SpeechTranscript? last;
    await _dictation.startSegment(
      language: DictationLanguage(languageCode),
      onResult: (result) {
        if (_controller.isClosed) return;
        _controller.add(
          last = SpeechTranscript(result.words, isFinal: result.isFinal),
        );
      },
      // A segment can end on silence or an error without a final result;
      // listeners still get one, empty if nothing was heard.
      onSegmentEnd: () {
        if (_controller.isClosed || (last?.isFinal ?? false)) return;
        _controller.add(SpeechTranscript(last?.text ?? '', isFinal: true));
      },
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
