import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/mods_screen_harness.dart';
import 'support/recording_service.dart';
import 'support/temp_library.dart';

/// The folders question of a drop (`docs/importing-mods.md` §1): asked per archive and only for one that holds more
/// than one mod, asked about one folder that holds several variants, each with its own `.ini`, and what each answer
/// installs.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempLibrary temp;

  setUp(() async {
    temp = await TempLibrary.create(prefix: 'zzz_drop_folders_');
  });

  /// Turns the real event loop and pumps until [finder] finds something, for up to two seconds.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// A folder of Ellen's variants, as an author ships them: each its own mod, and a readme beside them.
  Directory variants() {
    final folder = Directory(p.join(temp.root.path, 'drop', 'Ellen bikini'))..createSync(recursive: true);
    for (final variant in ['White', 'Black']) {
      File(p.join(folder.path, variant, 'ellen.ini'))
        ..createSync(recursive: true)
        ..writeAsStringSync('[TextureOverrideBody]\n');
    }
    File(p.join(folder.path, 'readme.txt')).writeAsStringSync('pick one');
    return folder;
  }

  /// A zip in the drop folder holding [entries], each a path inside it.
  File zip(String name, List<String> entries) {
    final archive = Archive();
    for (final entry in entries) {
      final bytes = '[TextureOverrideBody]\n'.codeUnits;
      archive.addFile(ArchiveFile(entry, bytes.length, bytes));
    }
    final file = File(p.join(temp.root.path, 'drop', name))..parent.createSync(recursive: true);
    return file..writeAsBytesSync(ZipEncoder().encode(archive)!);
  }

  /// Pastes [paths] on the Library, and waits for the first question: the folders question, or the review.
  Future<void> pasteAll(WidgetTester tester, List<String> paths) async {
    final service = RecordingService(temp)..install();
    await pumpModsScreen(tester, temp, const [], services: service.overrides);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': paths.join('\n')};
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.runAsync(() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });
    await waitFor(tester, find.byWidgetPredicate((widget) =>
        (widget is Text && widget.data == 'Pick what to install') || widget.key == const ValueKey('import_confirm')));
  }

  /// Pastes [folder] on the Library and waits for the folders question.
  Future<void> paste(WidgetTester tester, Directory folder) async {
    await pasteAll(tester, [folder.path]);
    expect(find.text('Pick what to install'), findsOneWidget, reason: 'two variants are two mods, so it asks');
  }

  /// Presses the review's Import and waits until the library holds [count] mods.
  Future<void> confirmReview(WidgetTester tester, int count) async {
    final confirm = find.byKey(const ValueKey('import_confirm'));
    await waitFor(tester, confirm);
    await tester.tap(confirm);
    await tester.pump();
    for (var i = 0; i < 60 && temp.mods.listSync().length < count; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  }

  /// Presses the folders window's install button, then the review's, and waits for the copy.
  Future<void> install(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await tester.pump();
    await confirmReview(tester, 1);
  }

  bool has(String relative) => File(p.join(temp.mods.path, relative)).existsSync();

  testWidgets('separate: each ticked variant is its own mod, named after the folder that holds it', (tester) async {
    await paste(tester, variants());
    await tester.tap(find.text('White/'));
    await tester.tap(find.text('Black/'));
    await tester.pump();

    await install(tester, 'Install 2 mods');

    expect(has('Ellen bikini White/ellen.ini'), isTrue);
    expect(has('Ellen bikini Black/ellen.ini'), isTrue);
  });

  testWidgets('one mod with every variant: the folder as it is, readme included', (tester) async {
    final folder = variants();
    await paste(tester, folder);
    await tester.tap(find.text('White/'));
    await tester.tap(find.text('Black/'));
    await tester.tap(find.text('One mod'));
    await tester.pump();

    await install(tester, 'Install 1 mod');

    expect(has('Ellen bikini/White/ellen.ini'), isTrue);
    expect(has('Ellen bikini/readme.txt'), isTrue);
    expect(Directory(folder.path).existsSync(), isTrue, reason: 'a folder the user dragged in is copied, not moved');
  });

  testWidgets('one mod with some variants: only those, as subfolders', (tester) async {
    await paste(tester, variants());
    await tester.tap(find.text('White/'));
    await tester.tap(find.text('One mod'));
    await tester.pump();

    await install(tester, 'Install 1 mod');

    expect(has('Ellen bikini/White/ellen.ini'), isTrue);
    expect(has('Ellen bikini/Black/ellen.ini'), isFalse);
  });

  testWidgets('three archives of one mod each are three mods, with no folders question', (tester) async {
    final archives = [
      for (final name in ['Ellen bikini', 'Ellen maid', 'Ellen suit']) zip('$name.zip', ['$name/ellen.ini']),
    ];
    await pasteAll(tester, [for (final archive in archives) archive.path]);

    expect(find.text('Pick what to install'), findsNothing);
    await confirmReview(tester, 3);

    expect(has('Ellen bikini/ellen.ini'), isTrue);
    expect(has('Ellen maid/ellen.ini'), isTrue);
    expect(has('Ellen suit/ellen.ini'), isTrue);
  });

  testWidgets("Don't install leaves out that archive, keeps it on the disk, and the rest installs", (tester) async {
    final maid = zip('Ellen maid.zip', ['Ellen maid/ellen.ini']);
    final suit = zip('Ellen suit.zip', ['White/ellen.ini', 'Black/ellen.ini']);
    await pasteAll(tester, [maid.path, suit.path]);
    expect(find.text('Pick what to install'), findsOneWidget, reason: 'the suit archive holds two mods');

    await tester.tap(find.text("Don't install"));
    await tester.pump();
    await confirmReview(tester, 1);

    expect(has('Ellen maid/ellen.ini'), isTrue);
    expect(temp.mods.listSync().map((entry) => p.basename(entry.path)), ['Ellen maid']);
    expect(suit.existsSync(), isTrue, reason: 'nothing of it was installed');
  });

  testWidgets('closing the folders question cancels the whole drop', (tester) async {
    final maid = zip('Ellen maid.zip', ['Ellen maid/ellen.ini']);
    await pasteAll(tester, [maid.path, variants().path]);
    expect(find.text('Pick what to install'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('import_confirm')), findsNothing);
    expect(temp.mods.listSync(), isEmpty);
    expect(maid.existsSync(), isTrue);
  });
}
