import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_ocr.dart';

/// Google ML Kit text recognition (Latin script), on the device: the
/// photo never leaves the phone.
class MlKitReceiptOcr implements ReceiptOcr {
  @override
  Future<List<OcrLine>> read(String imagePath) async {
    final recognizer = TextRecognizer();
    try {
      final text = await recognizer.processImage(
        InputImage.fromFilePath(imagePath),
      );
      return [
        for (final block in text.blocks)
          for (final line in block.lines)
            OcrLine(
              line.text,
              line.boundingBox.left,
              line.boundingBox.top,
              line.boundingBox.right,
              line.boundingBox.bottom,
            ),
      ];
    } finally {
      await recognizer.close();
    }
  }
}
