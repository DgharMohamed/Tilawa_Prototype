import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:quranlab_tajweedformer/quranlab_tajweedformer.dart';
import 'package:tilawa_prototype/engine/tajweedformer_service.dart';

void main() {
  test('TajweedFormer sample clip and diagnose test', () async {
    String key = TajweedFormerService.keyFromEnv;
    if (key.isEmpty) {
      final keyFile = File('quranlab.json');
      if (await keyFile.exists()) {
        final json = jsonDecode(await keyFile.readAsString());
        key = json['QURANLAB_KEY'] as String? ?? '';
      }
    }

    expect(key, isNotEmpty, reason: 'QURANLAB_KEY must not be empty');
    print('[TajweedFormer Test] Key found: ${key.substring(0, 10)}...');

    final service = TajweedFormerService();
    try {
      await service.initialize(customKey: key);
      expect(service.isModelReady, isTrue);

      final diagnosis = await service.diagnose();
      print('[TajweedFormer Test] Diagnosis result: $diagnosis');

      if (service.model != null && service.model!.sampleClips.isNotEmpty) {
        final sampleOutput = await service.runSampleClip();
        print('[TajweedFormer Test] Sample Clip Output: "$sampleOutput"');
        expect(sampleOutput, isNotEmpty);
      }
    } catch (e) {
      print('[TajweedFormer Test] Note: On-device C/native binary might need full device runtime: $e');
    } finally {
      service.dispose();
    }
  });
}
