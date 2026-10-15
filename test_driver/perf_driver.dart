import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

/// Writes every traced scenario (PERF_TRACE=1) as a Chrome-trace JSON next to the results; scripts/trace_summary.py ranks them.
Future<void> main() => integrationDriver(
  responseDataCallback: (data) async {
    if (data == null) return;
    final dir = Platform.environment['PERF_TRACE_DIR'] ?? 'build';
    Directory(dir).createSync(recursive: true);
    for (final e in data.entries) {
      if (!e.key.startsWith('trace-')) continue;
      final timeline = driver.Timeline.fromJson(
        e.value as Map<String, dynamic>,
      );
      await driver.TimelineSummary.summarize(timeline)
          .writeTimelineToFile(e.key, destinationDirectory: dir);
    }
  },
);
