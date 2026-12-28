import 'package:equatable/equatable.dart';

/// A piece of recognized speech.
class SpeechTranscript extends Equatable {
  final String text;

  /// False for partial results that may still change.
  final bool isFinal;

  const SpeechTranscript(this.text, {required this.isFinal});

  @override
  List<Object?> get props => [text, isFinal];
}

/// Speech recognition for voice commands.
///
/// Kept independent of any engine so the platform recognizer used today
/// can later be swapped for an on-device model (e.g. Whisper) without
/// touching the command logic.
abstract interface class SpeechToText {
  /// Partial transcripts of the current listening session, ending with a
  /// final one (empty when nothing was heard).
  Stream<SpeechTranscript> get transcripts;

  /// Starts listening in [languageCode] (ISO 639-1, e.g. `de`). Throws a
  /// [SpeechToTextUnavailableException] when recognition cannot run.
  Future<void> start({required String languageCode});

  /// Stops listening; the final transcript follows.
  Future<void> stop();

  Future<void> dispose();
}

class SpeechToTextUnavailableException implements Exception {
  /// Microphone or speech permission was denied (as opposed to no
  /// recognizer being available at all).
  final bool permissionDenied;

  const SpeechToTextUnavailableException({required this.permissionDenied});

  @override
  String toString() =>
      'SpeechToTextUnavailableException(permissionDenied: $permissionDenied)';
}
