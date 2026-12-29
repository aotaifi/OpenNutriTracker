/// One line of text found on a photo, with its box in image pixels.
class OcrLine {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;

  const OcrLine(this.text, this.left, this.top, this.right, this.bottom);

  double get centerY => (top + bottom) / 2;
}

/// Reads the text lines of a receipt photo, on the device.
abstract interface class ReceiptOcr {
  Future<List<OcrLine>> read(String imagePath);
}

abstract final class ReceiptLayout {
  /// The receipt as text, one printed row per line: OCR returns a name
  /// and its price as separate lines, so lines whose vertical centre lies
  /// within another's box are joined left to right.
  static String text(List<OcrLine> lines) {
    final sorted = [...lines]..sort((a, b) => a.centerY.compareTo(b.centerY));
    final rows = <List<OcrLine>>[];
    for (final line in sorted) {
      final row = rows.lastOrNull;
      final anchor = row?.first;
      if (anchor != null &&
          line.centerY >= anchor.top &&
          line.centerY <= anchor.bottom) {
        row!.add(line);
      } else {
        rows.add([line]);
      }
    }
    return [
      for (final row in rows)
        (row..sort((a, b) => a.left.compareTo(b.left)))
            .map((l) => l.text.trim())
            .join('  '),
    ].join('\n');
  }
}
