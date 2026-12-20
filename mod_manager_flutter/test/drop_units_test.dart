import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/models/mod_origin_seed.dart';
import 'package:mod_manager_flutter/services/archive_service.dart';
import 'package:mod_manager_flutter/services/config_service.dart';
import 'package:mod_manager_flutter/services/drop_units.dart';
import 'package:mod_manager_flutter/services/mod_manager_service.dart';
import 'package:mod_manager_flutter/services/update_apply/update_layout.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

/// How a drop is split for the folders question (`docs/importing-mods.md` §1): the mods inside one folder, a One mod
/// answer laid out as one folder, and which mods of a drop are siblings.
///
/// Run on real directories, since what is under test is what is on disk.
void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('zzz_drop_units_test_');
  });

  tearDown(() async {
    if (temp.existsSync()) await temp.delete(recursive: true);
  });

  /// Writes [files] under [root], each a path relative to it.
  Future<String> tree(String root, List<String> files) async {
    final dir = path.join(temp.path, root);
    for (final file in files) {
      final target = File(path.join(dir, file));
      await target.parent.create(recursive: true);
      await target.writeAsString('x');
    }
    return dir;
  }

  group('modsInside', () {
    test('finds each variant folder with an .ini of its own', () async {
      final folder = await tree('Ellen bikini', [
        'White/ellen.ini',
        'White/res/body.dds',
        'Black/ellen.ini',
        'Red/nested/ellen.ini',
        'readme.txt',
      ]);

      final mods = await modsInside(folder);

      expect(mods?.map(path.basename), ['Black', 'Red', 'White']);
    });

    test('looks through wrapper folders that hold one folder', () async {
      final folder = await tree('Ellen bikini', [
        'Ellen bikini/Variants/White/ellen.ini',
        'Ellen bikini/Variants/Black/ellen.ini',
      ]);

      final mods = await modsInside(folder);

      expect(mods?.map(path.basename), ['Black', 'White']);
    });

    test('an .ini at the top makes the folder one mod, its subfolders its resources', () async {
      final folder = await tree('Ellen', ['ellen.ini', 'White/white.ini', 'Black/black.ini']);

      expect(await modsInside(folder), isNull);
    });

    test('one mod with folders that hold no .ini stays one mod', () async {
      final folder = await tree('Ellen', ['Mod/ellen.ini', 'Previews/front.png']);

      expect(await modsInside(folder), isNull);
    });

    test('a variant shipped switched off is the author\'s choice, not a mod of its own', () async {
      final folder = await tree('Ellen', ['White/ellen.ini', 'DISABLED_Black/ellen.ini']);

      expect(await modsInside(folder), isNull);
    });

    test('looks past a folder of previews beside the one that holds the variants', () async {
      final folder = await tree('Ellen bikini', [
        'Mod/White/ellen.ini',
        'Mod/Black/ellen.ini',
        'Preview/front.png',
      ]);

      expect((await modsInside(folder))?.map(path.basename), ['Black', 'White']);
    });

    test('an .ini at the top that ZZMI skips does not make the folder one mod', () async {
      final folder = await tree('Ellen', ['DISABLED_merged.ini', 'White/ellen.ini', 'Black/ellen.ini']);

      expect((await modsInside(folder))?.map(path.basename), ['Black', 'White']);
    });

    test("macOS's __MACOSX and hidden folders are never mods", () async {
      final folder = await tree('Ellen', ['White/ellen.ini', '__MACOSX/White/._ellen.ini', '.cache/x.ini']);

      expect(await modsInside(folder), isNull);
    });

    test('a folder that cannot be read is one mod rather than a failed drop', () async {
      final folder = await tree('Ellen', ['White/ellen.ini', 'Black/ellen.ini']);
      final locked = Directory(path.join(folder, 'Black'));
      await Process.run('chmod', ['000', locked.path]);
      addTearDown(() => Process.run('chmod', ['755', locked.path]));

      expect(await modsInside(folder), isNull);
    }, skip: !Platform.isLinux);

    test('folders beside a shared ShaderFixes load together, so they are one mod', () async {
      final folder = await tree('Ellen', ['White/ellen.ini', 'Black/ellen.ini', 'ShaderFixes/abc-ps_replace.txt']);

      expect(await modsInside(folder), isNull);
    });
  });

  group('layOutCombined', () {
    test('copies a folder the user dragged in and leaves it where it is', () async {
      final white = await tree('Ellen/White', ['ellen.ini']);
      final black = await tree('Ellen/Black', ['ellen.ini']);

      final laid = await layOutCombined([white, black]);
      addTearDown(() => ArchiveService.deleteExtraction([laid.folder]));

      expect(ArchiveService.isExtracted(laid.folder), isTrue);
      expect(laid.parts.map(path.basename), ['White', 'Black']);
      expect(File(path.join(laid.folder, 'White', 'ellen.ini')).existsSync(), isTrue);
      expect(File(path.join(laid.folder, 'Black', 'ellen.ini')).existsSync(), isTrue);
      expect(Directory(white).existsSync(), isTrue);
    });

    test('moves a folder out of an extraction, and names a second of one name Name (2)', () async {
      final extraction = await Directory.systemTemp.createTemp('zzz_archive_extract_');
      addTearDown(() => ArchiveService.deleteExtraction([extraction.path]));
      final first = path.join(extraction.path, 'a', 'Mod');
      final second = path.join(extraction.path, 'b', 'Mod');
      for (final dir in [first, second]) {
        await File(path.join(dir, 'mod.ini')).create(recursive: true);
      }

      final laid = await layOutCombined([first, second]);
      addTearDown(() => ArchiveService.deleteExtraction([laid.folder]));

      expect(laid.parts.map(path.basename), ['Mod', 'Mod (2)']);
      expect(Directory(first).existsSync(), isFalse);
      expect(File(path.join(laid.folder, 'Mod (2)', 'mod.ini')).existsSync(), isTrue);
    });
  });

  group('importMods', () {
    late ModManagerService service;
    late Directory modsDir;

    setUp(() async {
      modsDir = await Directory(path.join(temp.path, 'mods')).create();
      final zzmiDir = await Directory(path.join(temp.path, 'zzmi')).create();
      SharedPreferences.setMockInitialValues({});
      final config = ConfigService(
        await SharedPreferences.getInstance(),
        configFile: File(path.join(temp.path, 'config.json')),
      );
      await config.setPaths(modsDir.path, zzmiDir.path);
      service = ModManagerService(config);
    });

    test('mods of one archive are siblings, and mods of separate archives are not', () async {
      final bikini = await tree('src/Ellen bikini', ['ellen.ini']);
      final maid = await tree('src/Ellen maid', ['ellen.ini']);
      final white = await tree('src/Suit/White', ['ellen.ini']);
      final black = await tree('src/Suit/Black', ['ellen.ini']);
      final seed = ModOriginSeed.importedArchive(archiveMd5: 'abc');

      await service.importMods(
        [bikini, maid, white, black],
        originSeeds: {for (final folder in [bikini, maid, white, black]) folder: seed},
        siblingKeys: {bikini: 'bikini.rar', maid: 'maid.rar', white: 'suit.rar', black: 'suit.rar'},
      );

      Future<String?> group(String mod) async => (await service.readModOrigin(mod))?.ingest?.siblingGroup;
      expect(await group('Ellen bikini'), isNull);
      expect(await group('Ellen maid'), isNull);
      expect(await group('White'), isNotNull);
      expect(await group('White'), await group('Black'));
    });

    test("a variant is recorded by its path inside the pack, which an update never replays", () async {
      final white = await tree('src/Ellen bikini/White', ['ellen.ini']);

      await service.importMods(
        [white],
        originSeeds: {white: ModOriginSeed.importedArchive(archiveMd5: 'abc')},
        nestedNames: {white: 'Ellen bikini/White'},
      );

      final ingest = (await service.readModOrigin('White'))?.ingest;
      expect(ingest?.folders, ['Ellen bikini/White']);
      // The next file holds the pack's one folder again: replaying would write every variant into this one.
      final layout = planUpdateLayout(ingest: ingest, incomingFolders: ['Ellen bikini']);
      expect(layout.canProceed, isFalse);
      expect(layout.problem, UpdateLayoutProblem.layoutChanged);
    });

    test('a folder laid out from several is recorded as a combined install of them', () async {
      final white = await tree('src/Suit/White', ['ellen.ini']);
      final black = await tree('src/Suit/Black', ['ellen.ini']);
      final laid = await layOutCombined([white, black]);
      addTearDown(() => ArchiveService.deleteExtraction([laid.folder]));

      await service.importMods(
        [laid.folder],
        originSeeds: {laid.folder: ModOriginSeed.importedArchive(archiveMd5: 'abc')},
        targetNames: {laid.folder: 'Ellen suit'},
        combinedFrom: {laid.folder: laid.parts},
        siblingKeys: {laid.folder: 'suit.rar'},
      );

      final ingest = (await service.readModOrigin('Ellen suit'))?.ingest;
      expect(ingest?.mode, IngestMode.combined);
      expect(ingest?.folders, ['White', 'Black']);
      expect(ingest?.siblingGroup, isNull);
      expect(File(path.join(modsDir.path, 'Ellen suit', 'Black', 'ellen.ini')).existsSync(), isTrue);
    });
  });
}
