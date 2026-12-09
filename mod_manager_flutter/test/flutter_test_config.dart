import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/services/api_service.dart';
import 'package:mod_manager_flutter/services/loadout_store.dart';
import 'package:mod_manager_flutter/services/log/logger.dart';

import 'support/failure_log_sink.dart';

/// **Suite-wide set-up.** Flutter runs this before `main()` in every test file
/// under `test/`, one isolate per file — there is nothing to import and nothing
/// to remember, which is the whole reason the guard lives here.
///
/// It closes the hole left by `ApiService.useLibraryForTests` being opt-in.
/// That method protects the tests that call it; this makes the tests that
/// *don't* fail loudly instead of quietly reading the developer's own
/// `<appData>/config.json` and scanning their real mod folder.
/// The loadouts store does the same for `<appData>/loadouts.json`.
///
/// It also gives every test a log that prints only when the test fails ([FailureLogSink]).
/// A test that installs its own router keeps it, since a file's own set-up runs after this one.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  ApiService.refuseRealLibraryInTests();
  LoadoutStore.refuseDefaultPathInTests();
  setUp(() => Log.install(LogRouter(sinks: [FailureLogSink()])));
  await testMain();
}
