import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the `window_manager` plugin until the test ends, and returns the names of the methods called on it,
/// in order. `isMaximized` answers what [maximized] returns at the call.
List<String> mockWindowManager({bool Function()? maximized}) {
  const channel = MethodChannel('window_manager');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call.method);
    return call.method == 'isMaximized' ? maximized?.call() ?? false : null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}
