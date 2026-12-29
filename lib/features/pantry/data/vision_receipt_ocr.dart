import 'package:flutter/services.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_ocr.dart';

/// Apple Vision text recognition (iOS), on the device: see AppDelegate.swift.
class VisionReceiptOcr implements ReceiptOcr {
  static const _channel = MethodChannel('ont/receipt_ocr');

  @override
  Future<List<OcrLine>> read(String imagePath) async {
    final lines = await _channel.invokeListMethod<Map>('read', imagePath) ?? [];
    return [
      for (final l in lines)
        OcrLine(
          l['text'] as String,
          (l['left'] as num).toDouble(),
          (l['top'] as num).toDouble(),
          (l['right'] as num).toDouble(),
          (l['bottom'] as num).toDouble(),
        ),
    ];
  }
}
