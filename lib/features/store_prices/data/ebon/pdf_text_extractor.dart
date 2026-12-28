import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

/// Reads the text layer of a PDF. Behind an interface so the receipt
/// import can be tested without the native PDF engine.
abstract interface class PdfTextExtractor {
  /// The text of every page, pages separated by a blank line. Throws a
  /// [PdfTextExtractionException] when the file cannot be read.
  Future<String> extractText(Uint8List pdfBytes);
}

class PdfTextExtractionException implements Exception {
  final String message;
  const PdfTextExtractionException(this.message);

  @override
  String toString() => 'PdfTextExtractionException: $message';
}

/// [PdfTextExtractor] on PDFium via `pdfrx` (MIT; PDFium is BSD-3/Apache-2.0).
/// Uses the structured text so lines come out in reading order, one
/// receipt line per text line.
class PdfrxTextExtractor implements PdfTextExtractor {
  const PdfrxTextExtractor();

  @override
  Future<String> extractText(Uint8List pdfBytes) async {
    PdfDocument? document;
    try {
      await pdfrxFlutterInitialize();
      document = await PdfDocument.openData(
        pdfBytes,
        sourceName: 'ebon-${pdfBytes.length}-${pdfBytes.hashCode}',
      );
      final buffer = StringBuffer();
      for (final page in document.pages) {
        final text = await page.loadStructuredText();
        buffer
          ..writeln(text.fullText)
          ..writeln();
      }
      return buffer.toString();
    } catch (e) {
      throw PdfTextExtractionException(e.toString());
    } finally {
      await document?.dispose();
    }
  }
}
