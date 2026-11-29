import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/services/log/log_format.dart';
import 'package:mod_manager_flutter/services/log/log_level.dart';
import 'package:mod_manager_flutter/services/log/log_record.dart';
import 'package:mod_manager_flutter/services/log/log_sinks.dart';
import 'package:mod_manager_flutter/services/log/logger.dart';

/// A sink that keeps every record, at every level, for a test about what is logged.
class LogCapture extends LogSink {
  LogCapture();

  /// A capture installed as the log's only sink until the end of the current test.
  factory LogCapture.install() {
    final capture = LogCapture();
    Log.install(LogRouter(sinks: [capture]));
    addTearDown(() => Log.install(LogRouter()));
    return capture;
  }

  final records = <LogRecord>[];

  /// The rendered line of each record, index-aligned with [records].
  final lines = <String>[];

  /// The records whose message is [message], in the order they were logged.
  List<LogRecord> withMessage(String message) => [
        for (final record in records)
          if (record.message == message) record,
      ];

  @override
  LogFormat get format => LogFormat.file;

  @override
  LogLevel get threshold => LogLevel.debug;

  @override
  void write(LogRecord record, String line) {
    records.add(record);
    lines.add(line);
  }
}
