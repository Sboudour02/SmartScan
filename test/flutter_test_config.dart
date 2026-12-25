import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Comparateur de goldens tolérant aux micro-différences de rendu
/// entre plateformes (les goldens ont été générés sur une autre
/// machine que le runner CI Linux : écart observé de 0,12 % sur les
/// écrans de réglages). Au-delà de 0,5 % de pixels différents, le
/// test échoue toujours.
class _TolerantGoldenComparator extends LocalFileComparator {
  _TolerantGoldenComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (!result.passed && result.diffPercent <= 0.5) {
      result.dispose();
      return true;
    }
    if (!result.passed) {
      throw FlutterError(
        await generateFailureOutput(result, golden, basedir),
      );
    }
    result.dispose();
    return result.passed;
  }
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  goldenFileComparator = _TolerantGoldenComparator(
    Uri.parse('test/flutter_test_config.dart'),
  );
  await testMain();
}
