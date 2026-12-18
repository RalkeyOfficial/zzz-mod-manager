import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mod_manager_flutter/l10n/app_localizations.dart';
import 'package:mod_manager_flutter/models/app_notification.dart';
import 'package:mod_manager_flutter/models/character_info.dart';
import 'package:mod_manager_flutter/models/gamebanana/gamebanana.dart';
import 'package:mod_manager_flutter/models/mod_download.dart';
import 'package:mod_manager_flutter/models/mod_metadata.dart';
import 'package:mod_manager_flutter/models/mod_origin.dart';
import 'package:mod_manager_flutter/models/origin_enums.dart';
import 'package:mod_manager_flutter/services/origin_write.dart';
import 'package:mod_manager_flutter/screens/dialogs/patch_install_flow.dart';
import 'package:mod_manager_flutter/screens/dialogs/patch_install_prompt.dart';
import 'package:mod_manager_flutter/services/backup/snapshot_service.dart';
import 'package:mod_manager_flutter/services/folder_contents.dart';
import 'package:mod_manager_flutter/services/layer_store.dart';
import 'package:mod_manager_flutter/services/mod_metadata_repository.dart';
import 'package:mod_manager_flutter/services/mod_metadata_service.dart';
import 'package:mod_manager_flutter/services/origin_status.dart';
import 'package:mod_manager_flutter/services/patch_destination_ranking.dart';
import 'package:mod_manager_flutter/services/patch_detection.dart';
import 'package:mod_manager_flutter/services/patch_placement.dart';
import 'package:mod_manager_flutter/services/patch_scan.dart';
import 'package:mod_manager_flutter/services/update_apply/update_applier.dart';
import 'package:mod_manager_flutter/services/update_check.dart';
import 'package:mod_manager_flutter/utils/state_providers.dart';
import 'package:path/path.dart' as p;

import 'support/origin_shorthand.dart';

/// **The patch install, shared by both ways a mod gets into the library.**
///
/// The copy sits in the middle of it — the question has to be asked before, and
/// every write it leads to can only happen after — so this is two halves that
/// have to agree about the same folder. It went wrong once already by being
/// written twice, in two screens, and this file is mostly about the halves
/// lining up:
///
/// - a folder going *into* an existing mod must be taken out of the import, or
///   it lands twice;
/// - a folder whose write was refused must be left *in* it, or it is lost;
/// - nothing may be said about a mod the import did not actually create.
///
/// The other subject here is what the two entry points do **not** share: a
/// download from the Marketplace knows which mod page it came from, and a folder
/// dragged off a disk does not. The second one still installs; it just has no
/// identity to record.
class _FakeTagStore implements ModCharacterTagStore {
  final Map<String, String> tags = {};

  @override
  Map<String, String> get modCharacterTags => Map.of(tags);

  @override
  Future<bool> setModCharacterTag(String modId, String characterId) async {
    tags[modId] = characterId;
    return true;
  }

  @override
  Future<bool> removeModCharacterTag(String modId) async {
    tags.remove(modId);
    return true;
  }
}

class _FakeActivation implements ModActivationPort {
  final Set<String> active = {};

  @override
  Future<bool> isActive(String modName) async => active.contains(modName);

  @override
  Future<bool> activate(String modName) async => active.add(modName);

  @override
  Future<bool> deactivate(String modName) async => active.remove(modName);
}

/// A patch write whose copy fails part-way, after the folder may already have changed.
class _CopyFailsApplier extends UpdateApplier {
  _CopyFailsApplier({required super.snapshots}) : super(activation: _FakeActivation());

  @override
  Future<UpdateApplyResult> applyPatchInto({
    required String modName,
    required Directory modFolder,
    required Directory source,
    required FolderContents incoming,
    required FolderContents existing,
    required PatchPlacement placement,
    DownloadKey? layer,
    void Function(UpdateWriteStep step)? onStep,
  }) async => UpdateApplyResult.failed(UpdateApplyFailure.copy);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations loc;

  setUpAll(() async {
    loc = AppLocalizations(const Locale('en'));
    await loc.load();
  });

  late Directory tmp;
  late String modsPath;
  late Directory sources;
  late UpdateApplier applier;
  late Map<String, ModOrigin?> origins;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('zzz_patch_flow_');
    modsPath = p.join(tmp.path, 'mods');
    await Directory(modsPath).create(recursive: true);
    sources = Directory(p.join(tmp.path, 'extract'))..createSync();
    applier = UpdateApplier(
      snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups')),
      activation: _FakeActivation(),
    );
    origins = {};
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  void write(String root, String relative, String contents) {
    final file = File(p.join(root, relative.replaceAll('/', p.separator)));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(contents);
  }

  String? read(String root, String relative) {
    final file = File(p.join(root, relative.replaceAll('/', p.separator)));
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  /// A mod already in the library, with whatever origin block it carries.
  String library(String name, Map<String, String> files, {ModOrigin? origin}) {
    for (final entry in files.entries) {
      write(p.join(modsPath, name), entry.key, entry.value);
    }
    origins[name] = origin;
    return name;
  }

  /// A folder an import is about to create, still in its temp directory.
  String incoming(String name, Map<String, String> files) {
    final root = p.join(sources.path, name);
    Directory(root).createSync(recursive: true);
    for (final entry in files.entries) {
      write(root, entry.key, entry.value);
    }
    return root;
  }

  /// Stands in for the sidecar. Records the amendment each mod ends up with.
  Future<OriginWriteResult> amend(
    String modName,
    ModOrigin? Function(ModOrigin? current) update,
  ) async {
    origins[modName] = update(origins[modName]);
    return OriginWriteResult.written;
  }

  const patchFromAPage = PatchIdentity(
    modId: 5100,
    file: GbFile(idRow: 91000, version: '1.2', description: 'white hair ver'),
    archiveMd5: 'abc123',
  );

  Future<PatchInstallDecision> decide({
    required List<String> folders,
    required Map<String, PatchDestination> answers,
  }) =>
      resolvePatchDestinations(
        scan: PlannedPatchScan(
          iniPatches: {for (final f in folders) p.basename(f)},
        ),
        destinations: answers,
        folders: folders,
        modsPath: modsPath,
      );

  /// Which library folder the prompt offers first.
  ///
  /// Composition over a real directory: the fingerprint comes out of the walk
  /// the patch verdict was reached on, the names out of the library on disk, and
  /// the author's requirement is matched against **recorded origins**. The
  /// ordering rule itself is `patch_destination_ranking_test.dart`.
  group('which folder a patch is offered', () {
    ModInfo mod(String name, {int? modId}) => ModInfo(
          id: name,
          name: name,
          characterId: 'ellen',
          isActive: false,
          origin: modId == null
              ? null
              : originFixture(
                  source: 'gamebanana',
                  modId: modId,
                  modIdConfidence: OriginConfidence.exact,
                  provenance: OriginProvenance.downloaded,
                ),
        );

    Future<List<DestinationRank>> rank(
      String patchFolder, {
      required List<ModInfo> library,
      List<GbRequirement> requirements = const <GbRequirement>[],
    }) async {
      final scan = await scanPlannedMods([
        PlannedMod(name: p.basename(patchFolder), sources: {patchFolder: ''}),
      ]);
      final ranked = await rankPatchDestinations(
        scan: scan,
        library: library,
        modsPath: modsPath,
        patchRequirements: requirements,
      );
      return ranked[p.basename(patchFolder)]!;
    }

    test('the folder holding the files the patch replaces comes first',
        () async {
      library('Ellen Bikini', {'ellen.ini': 'x', 'EllenHairADiffuse.dds': 'a'});
      library('Ellen School', {
        'ellen.ini': 'x',
        'Textures/EllenBodyADiffuse.dds': 'a',
        'EllenHairADiffuse.dds': 'a',
      });
      final patch = incoming('Ellen Fix', {
        'EllenBodyADiffuse.dds': 'new',
        'EllenHairADiffuse.dds': 'new',
      });

      final ranked = await rank(
        patch,
        library: [mod('Ellen Bikini'), mod('Ellen School')],
      );

      expect(ranked.first.modId, 'Ellen School');
      expect(ranked.first.matched, 2,
          reason: 'matched by name, wherever the folder keeps them');
      expect(ranked.last.matched, 1);
    });

    test('the mod the author linked leads, matching nothing at all', () async {
      library('Ellen School', {'ellen.ini': 'x', 'EllenBodyADiffuse.dds': 'a'});
      library('Ellen Bikini', {'ellen.ini': 'x'}, );
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(
        patch,
        library: [mod('Ellen School'), mod('Ellen Bikini', modId: 585282)],
        requirements: const [
          GbRequirement(
            label: 'Ellen Bikini',
            url: 'https://gamebanana.com/mods/585282',
          ),
        ],
      );

      expect(ranked.first.modId, 'Ellen Bikini');
      expect(ranked.first.requiredByAuthor, isTrue);
      expect(ranked.first.matched, 0);
    });

    test('an untracked folder can never answer for a requirement', () async {
      // Nothing on it says what it is, so nothing can match the author's link —
      // and it is still offered, like every other folder.
      library('Ellen School', {'ellen.ini': 'x', 'EllenBodyADiffuse.dds': 'a'});
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(
        patch,
        library: [mod('Ellen School')],
        requirements: const [
          GbRequirement(
            label: 'Some mod',
            url: 'https://gamebanana.com/mods/585282',
          ),
        ],
      );

      expect(ranked.single.requiredByAuthor, isFalse);
      expect(ranked.single.matched, 1);
    });

    test('a requirement that names no mod changes nothing', () async {
      library('Ellen School', {'ellen.ini': 'x', 'EllenBodyADiffuse.dds': 'a'});
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(
        patch,
        library: [mod('Ellen School', modId: 585282)],
        requirements: const [
          GbRequirement(
            label: 'XXMI',
            url: 'https://github.com/SpectrumQT/XXMI-Launcher',
          ),
        ],
      );

      expect(ranked.single.requiredByAuthor, isFalse);
    });

    test('a folder that is gone is offered with nothing said about it',
        () async {
      // The list must hold every folder the user can see, and a folder we could
      // not read is one we know nothing about rather than one to hide.
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});

      final ranked = await rank(patch, library: [mod('Never Existed')]);

      expect(ranked.single.modId, 'Never Existed');
      expect(ranked.single.hasSignal, isFalse);
    });

    test('an empty library is not walked at all', () async {
      final patch = incoming('Ellen Fix', {'EllenBodyADiffuse.dds': 'new'});
      final scan = await scanPlannedMods([
        PlannedMod(name: 'Ellen Fix', sources: {patch: ''}),
      ]);

      final ranked = await rankPatchDestinations(
        scan: scan,
        library: const [],
        modsPath: modsPath,
      );

      expect(ranked, isEmpty);
    });
  });

  group('what the answers mean for the copy', () {
    test('a folder going into an existing mod is taken out of the import',
        () async {
      // Otherwise it lands twice: once written over the mod the user picked,
      // and once as a new mod folder of its own.
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      expect(decision.writes.keys, ['Ellen Fix']);
      expect(decision.excludes(folder), isTrue);
      expect(decision.refused, isEmpty);
    });

    test('an answer into a mod none of whose files the patch matches is refused with the names its sentence needs',
        () async {
      // Resolved before anything is copied, so the refusal can send the question back with nothing installed.
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'});
      final folder = incoming('Some Other Fix', {'Totally Unrelated.dds': 'x'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Some Other Fix':
              const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      expect(decision.writes, isEmpty);
      expect(decision.refused.keys, ['Some Other Fix']);
      expect(decision.refused['Some Other Fix']!.reason, PatchRefusal.wrongMod);
      expect(decision.refused['Some Other Fix']!.mod, 'Ellen');
    });

    test('a mod folder holding its own files twice is refused, not asked about',
        () async {
      // No install path creates that shape — the import picker settles
      // separate-or-combined before anything is copied — so the folder was
      // assembled by hand and is what needs sorting out.
      library('Ellen', {
        'sfw/Body.dds': 'v1',
        'nsfw/Body.dds': 'v1',
      });
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      expect(decision.refused['Ellen Fix']?.reason, PatchRefusal.brokenMod);
      expect(decision.writes, isEmpty);
    });

    test('a mod deleted between the question and the answer is refused',
        () async {
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Gone', modName: 'Gone'),
        },
      );

      expect(decision.refused['Ellen Fix']?.reason, PatchRefusal.goneMod);
      expect(decision.refused['Ellen Fix']?.mod, 'Gone');
    });

    test('naming what a patch applies to keeps it in the import', () async {
      // The other destination: its own folder, plus an answer about which mod
      // it patches. Nothing is written over anything.
      final folder = incoming('Ellen Fix', {'fix.ini': 'x'});

      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallAsNewMod(
            base: ModDownload(
              modId: 7100,
              modIdConfidence: OriginConfidence.user,
            ),
            baseName: 'Ellen Swimsuit',
          ),
        },
      );

      expect(decision.writes, isEmpty);
      expect(decision.excludes(folder), isFalse);
      expect(decision.namedBases['Ellen Fix']!.modId, 7100);
    });
  });

  group('the writes, after the copy', () {
    test('the patch is written where the mod keeps its files', () async {
      // The mod keeps its textures in a subfolder and the patch ships at the
      // root. Written at the root it lands *beside* the mod instead of over
      // it — every reference still resolves to the original and nothing
      // changes in the game, with no error anywhere.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      final lines = await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
      );

      expect(read(p.join(modsPath, 'Ellen'), 'Textures/Body.dds'), 'v2');
      expect(read(p.join(modsPath, 'Ellen'), 'Body.dds'), isNull,
          reason: 'the patch never adds a second copy beside the real one');
      expect(lines.map((l) => l.title), contains(loc.t('mods.snackbar.patch_applied_title')));
    });

    test('the mod a patch went into has its keys read again', () async {
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final keysDropped = <String>[];

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        onPatched: keysDropped.add,
      );

      expect(keysDropped, ['Ellen']);
    });

    test('the write into an existing mod runs marked as writing that mod', () async {
      // What holds a press on that mod's switch until the write is done.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final marked = <String>[];
      String? readDuringWrite;

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        whileWriting: (modId, write) async {
          marked.add(modId);
          final result = await write();
          readDuringWrite = read(p.join(modsPath, 'Ellen'), 'Textures/Body.dds');
          return result;
        },
      );

      expect(marked, ['Ellen']);
      expect(readDuringWrite, 'v2', reason: 'the write ran inside the mark');
    });

    test('a mod whose patch write failed part-way has its keys read again', () async {
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final keysDropped = <String>[];

      final lines = await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: _CopyFailsApplier(snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups'))),
        amend: amend,
        patch: patchFromAPage,
        onPatched: keysDropped.add,
      );

      expect(lines.map((l) => l.title), contains(loc.t('mods.snackbar.patch_write_failed_title')));
      expect(keysDropped, ['Ellen']);
    });

    /// A container holding a session verdict for Ellen and for a mod the install doesn't touch.
    ProviderContainer withVerdicts() {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(modUpdateChecksProvider.notifier).state = {
        'Ellen': const UpdateCheck(outcome: UpdateOutcome.upToDate),
        'Lycaon': const UpdateCheck(outcome: UpdateOutcome.upToDate),
      };
      return container;
    }

    test("the mod a patch went into loses its session verdict, and only it", () async {
      // The verdict names the folder's layers, and the patch is one it doesn't know.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final container = withVerdicts();

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
        onPatchedInto: (modId) => forgetUpdateCheck(container, modId),
      );

      expect(container.read(modUpdateChecksProvider).keys, ['Lycaon']);
    });

    test('a mod whose patch write failed keeps its session verdict', () async {
      // Nothing was recorded on it, so its layers are what the verdict names.
      library('Ellen', {'ellen.ini': 'x', 'Textures/Body.dds': 'v1'});
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );
      final container = withVerdicts();

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: _CopyFailsApplier(snapshots: SnapshotService(rootPath: p.join(tmp.path, 'backups'))),
        amend: amend,
        patch: patchFromAPage,
        onPatchedInto: (modId) => forgetUpdateCheck(container, modId),
      );

      expect(container.read(modUpdateChecksProvider).keys, {'Ellen', 'Lycaon'});
    });

    test('a mod page download is recorded against the mod it went into',
        () async {
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'},
          origin: originFixture(
            provenance: OriginProvenance.downloaded,
            source: 'gamebanana',
            modId: 4001,
            modIdConfidence: OriginConfidence.exact,
          ));
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
      );

      final origin = origins['Ellen']!;
      expect(origin.modId, 4001,
          reason: 'the folder is still the base mod — that is what its origin '
              'says and what it mostly is');
      expect(origin.ingest?.patchShaped ?? false, isFalse,
          reason: 'the mirror-image mistake: that flag says the folder *is* a '
              'patch missing its base, which is the opposite of this');
      expect(origin.needsBase, isFalse,
          reason: 'nothing about this folder is unanswered');
      final layer = origin.patches.single;
      expect(layer.modId, 5100);
      expect(layer.role, DownloadRole.patch,
          reason: 'it went on top of what was already there');
      expect(layer.modIdConfidence, OriginConfidence.exact,
          reason: 'the one path to exact for a layer nobody identified by '
              'hand: we performed this download and know what it was');
      expect(layer.version, '1.2');
      expect(layer.archiveMd5, 'abc123');
    });

    test('a folder dragged off a disk is recorded by its name, its uid and its files',
        () async {
      // It has no mod page, so the layer has no id and cannot be checked for updates.
      // The files it wrote are still recorded, which is what lets a base update put it back and Take out remove it.
      final was = originFixture(
        provenance: OriginProvenance.downloaded,
        source: 'gamebanana',
        modId: 4001,
        modIdConfidence: OriginConfidence.exact,
      ).withLayerUids();
      library('Ellen', {'ellen.ini': 'x', 'Body.dds': 'v1'}, origin: was);
      // On disk too, as the scan leaves it: the write reads the sidecar, and the store is filed under its base.
      await ModMetadataService().write(p.join(modsPath, 'Ellen'), ModMetadata(origin: was));
      final folder = incoming('Ellen Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Ellen Fix': const InstallIntoMod(modId: 'Ellen', modName: 'Ellen'),
        },
      );

      final lines = await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
      );

      expect(read(p.join(modsPath, 'Ellen'), 'Body.dds'), 'v2',
          reason: 'the install itself is the same operation either way');
      final recorded = origins['Ellen']!;
      expect(recorded.base, was.base, reason: 'the mod underneath is untouched');
      final layer = recorded.patches.single;
      expect(layer.modId, isNull, reason: 'no invented identity');
      expect(layer.name, 'Ellen Fix', reason: 'named after what it was dropped as');
      expect(layer.uid, isNotNull);
      expect(layer.files.map((file) => file.path), ['Body.dds']);
      expect(recorded.ingest?.patchFiles, ['Body.dds']);
      // The mod's own Body.dds is kept under the recorded mod's layer, which is what Take out brings back.
      expect(recorded.base!.uid, was.base!.uid);
      expect(layer.uid, isNot(was.base!.uid));
      expect(await const LayerStore().held(Directory(p.join(modsPath, 'Ellen'))), {(was.base!.uid!, 'body.dds')});
      final store = File(p.join(
          LayerStore.directoryFor(Directory(p.join(modsPath, 'Ellen')), was.base!.uid!).path, 'Body.dds${LayerStore.suffix}'));
      expect(store.readAsStringSync(), 'v1');
      expect(lines.map((l) => l.title),
          contains(loc.t('mods.snackbar.patch_applied_title')));
    });

    test('an untracked mod can still be patched', () async {
      // Most of a library that predates origin tracking has no block at all.
      library('Hand Copied', {'mod.ini': 'x', 'Body.dds': 'v1'});
      final folder = incoming('Fix', {'Body.dds': 'v2'});
      final decision = await decide(
        folders: [folder],
        answers: {
          'Fix': const InstallIntoMod(
              modId: 'Hand Copied', modName: 'Hand Copied'),
        },
      );

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
        patch: patchFromAPage,
      );

      expect(read(p.join(modsPath, 'Hand Copied'), 'Body.dds'), 'v2');
      expect(origins['Hand Copied']!.downloads.last.modId, isNotNull,
          reason: 'a block is created for it — the patch is a fact about the '
              'folder whether or not the folder was tracked');
    });

    test('a new patch folder is marked, and the base named where it was given',
        () async {
      // The write that outlives the warning: a patch folder is legible exactly
      // once, before the user drags the base mod's files in around it.
      origins['Ellen Fix'] =
          const ModOrigin(provenance: OriginProvenance.importedFolder);
      origins['Some Patch'] =
          const ModOrigin(provenance: OriginProvenance.importedFolder);

      final decision = PatchInstallDecision(
        scan: const PlannedPatchScan(iniPatches: {'Ellen Fix', 'Some Patch'}),
        destinations: const {
          'Ellen Fix': InstallAsNewMod(
            base: ModDownload(
              modId: 7100,
              modIdConfidence: OriginConfidence.user,
            ),
            baseName: 'Ellen Swimsuit',
          ),
        },
      );

      await applyPatchInstall(
        loc,
        decision: decision,
        importedMods: const ['Ellen Fix', 'Some Patch'],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
      );

      // **The flag is the question, and answering it retires it.** Naming the
      // base puts that mod at the bottom of the stack, so there is nothing left
      // to ask — and leaving the flag set would have the resolve dialog go on
      // asking about a folder whose base is on file.
      expect(origins['Ellen Fix']!.needsBase, isFalse,
          reason: 'they just said what it patches');
      expect(origins['Ellen Fix']!.base!.modId, 7100,
          reason: 'and it went underneath');

      expect(origins['Some Patch']!.ingest!.patchShaped, isTrue);
      expect(origins['Some Patch']!.needsBase, isTrue,
          reason: 'nobody said, so the question is still open');
    });

    test('the mark reaches the sidecar in a form the card reads', () async {
      // Through the **real** repository and read back off the filesystem, not
      // from the object that was written: the point of the mark is that it is
      // there for a scan weeks later, and a fake amender cannot show that.
      final repository = ModMetadataRepository(
        _FakeTagStore(),
        modsPath: () => modsPath,
        legacyImagesPath: () => p.join(tmp.path, 'legacy'),
      );
      write(p.join(modsPath, 'Ellen Fix'), 'fix.ini',
          '[TextureOverrideBody]\nps-t0 = R\n\n[R]\nfilename = Body.dds\n');
      await repository.recordOrigin(
        'Ellen Fix',
        originFixture(
          provenance: OriginProvenance.downloaded,
          source: 'gamebanana',
          modId: 5100,
          modIdConfidence: OriginConfidence.exact,
          fileId: 91000,
          versionConfidence: OriginConfidence.exact,
        ),
      );

      await applyPatchInstall(
        loc,
        decision: const PatchInstallDecision(
          scan: PlannedPatchScan(iniPatches: {'Ellen Fix'}),
        ),
        importedMods: const ['Ellen Fix'],
        modsPath: modsPath,
        applier: applier,
        amend: repository.updateOrigin,
      );

      final sidecar =
          await ModMetadataService().read(p.join(modsPath, 'Ellen Fix'));
      final origin = sidecar!.origin!;
      expect(origin.ingest!.patchShaped, isTrue);
      expect(origin.needsBase, isTrue);
      expect(modOriginStatus(origin), ModOriginStatus.secondIdentityUnknown,
          reason: 'the amber mark on the card, and its own sentence');
      expect(modNeedsAttention(origin), isTrue,
          reason: 'and it is counted, because naming the base clears it');
    });

    /// **Naming the base is an instruction to install it**, not a note about it.
    /// A folder holding only a patch does nothing in the game, so recording the
    /// answer and stopping there left the user exactly where they started.
    group('the base the user named', () {
      const base = ModDownload(
        modId: 7100,
        modIdConfidence: OriginConfidence.user,
      );
      final file = GbFile.fromJson(const {
        '_idRow': 91000,
        '_sFile': 'ellen_swimsuit.zip',
      });

      PatchInstallDecision decisionFor(PatchDestination destination) =>
          PatchInstallDecision(
            scan: const PlannedPatchScan(iniPatches: {'Ellen Fix'}),
            destinations: {'Ellen Fix': destination},
          );

      test('it is fetched and written into that patch\'s folder', () async {
        origins['Ellen Fix'] =
            const ModOrigin(provenance: OriginProvenance.importedFolder);
        final asked = <String>[];

        final lines = await applyPatchInstall(
          loc,
          decision: decisionFor(
            InstallAsNewMod(base: base, baseName: 'Ellen', baseFile: file),
          ),
          importedMods: const ['Ellen Fix'],
          modsPath: modsPath,
          applier: applier,
          amend: amend,
          installBase: (modName, named, chosen) async {
            asked.add('$modName:${named.modId}:${chosen.idRow}');
            return true;
          },
        );

        expect(asked, ['Ellen Fix:7100:91000']);
        expect(lines, isEmpty,
            reason: 'the folder works now, so there is nothing to warn about');
      });

      test('the answer is recorded before the download starts', () async {
        // A cancelled or failed fetch has to leave the answer the user gave.
        // Written afterwards, it would be lost with the download.
        origins['Ellen Fix'] =
            const ModOrigin(provenance: OriginProvenance.importedFolder);

        final lines = await applyPatchInstall(
          loc,
          decision: decisionFor(
            InstallAsNewMod(base: base, baseName: 'Ellen', baseFile: file),
          ),
          importedMods: const ['Ellen Fix'],
          modsPath: modsPath,
          applier: applier,
          amend: amend,
          installBase: (modName, named, chosen) async => false,
        );

        expect(origins['Ellen Fix']!.base!.modId, base.modId,
            reason: 'they said what it patches, and that stands');
        // **The record is the answer, not a claim the bytes arrived.** The
        // fetch failed, so the folder still holds only the patch — and the
        // warning is what says so, exactly as it did before the record existed.
        expect(lines.single.title, loc.t('mods.snackbar.import_patch_title'),
            reason: 'the folder still does not work, so it still says so');
      });

      test('an answer with no file to install fetches nothing', () async {
        // "I don't know which file" names the mod and stops there — there is
        // nothing to install, and the newest is a guess this must not make.
        origins['Ellen Fix'] =
            const ModOrigin(provenance: OriginProvenance.importedFolder);
        var called = false;

        await applyPatchInstall(
          loc,
          decision: decisionFor(
            const InstallAsNewMod(base: base, baseName: 'Ellen'),
          ),
          importedMods: const ['Ellen Fix'],
          modsPath: modsPath,
          applier: applier,
          amend: amend,
          installBase: (modName, named, chosen) async {
            called = true;
            return true;
          },
        );

        expect(called, isFalse);
        expect(origins['Ellen Fix']!.base!.modId, base.modId);
      });

      test('a mod the import never created is not fetched for', () async {
        var called = false;

        await applyPatchInstall(
          loc,
          decision: decisionFor(
            InstallAsNewMod(base: base, baseName: 'Ellen', baseFile: file),
          ),
          importedMods: const [],
          modsPath: modsPath,
          applier: applier,
          amend: amend,
          installBase: (modName, named, chosen) async {
            called = true;
            return true;
          },
        );

        expect(called, isFalse);
      });
    });

    test('nothing is said or written about a mod the import did not create',
        () async {
      // A folder that already existed is skipped rather than replaced, so it
      // is not there to be marked — and a warning naming it would point at
      // somebody else's mod.
      origins['Ellen Fix'] =
          const ModOrigin(provenance: OriginProvenance.importedFolder);

      final lines = await applyPatchInstall(
        loc,
        decision: const PatchInstallDecision(
          scan: PlannedPatchScan(iniPatches: {'Ellen Fix'}),
        ),
        importedMods: const [],
        modsPath: modsPath,
        applier: applier,
        amend: amend,
      );

      expect(origins['Ellen Fix']!.ingest?.patchShaped ?? false, isFalse);
      expect(lines, isEmpty);
    });
  });

  group('what the user is told', () {
    List<NotificationLines> linesFor(PatchInstallDecision decision,
            {List<String> imported = const []}) =>
        patchInstallLines(loc,
            decision: decision, importedMods: imported, patchedInto: const {},
            writeFailures: const []);

    test('a patch nobody answered for stays until closed', () async {
      // The mod does not work until the user puts the mod it patches in with
      // it, and eight seconds is not long enough to find that out.
      final lines = linesFor(
        const PatchInstallDecision(
          scan: PlannedPatchScan(iniPatches: {'Ellen Fix'}),
        ),
        imported: ['Ellen Fix'],
      );

      expect(lines.single.title, loc.t('mods.snackbar.import_patch_title'));
      expect(lines.single.body, contains('Ellen Fix'));
      expect(lines.single.stays, isTrue);
    });

    test('naming the base is not the same as having it', () async {
      // **The warning is silenced by a folder that works, not by an answer about
      // it.** Naming the base used to suppress this on its own — and the folder
      // still did nothing in the game, with the one sentence that would have
      // said so now gone.
      final lines = linesFor(
        const PatchInstallDecision(
          scan: PlannedPatchScan(iniPatches: {'Ellen Fix'}),
          destinations: {
            'Ellen Fix': InstallAsNewMod(
              base: ModDownload(
                modId: 7100,
                modIdConfidence: OriginConfidence.user,
              ),
            ),
          },
        ),
        imported: ['Ellen Fix'],
      );

      expect(lines.single.title, loc.t('mods.snackbar.import_patch_title'),
          reason: 'nothing was installed, so there is as much left to do as '
              'if they had said nothing');
    });

    test('a base that was actually installed says nothing', () async {
      // The folder holds both downloads now. There is nothing to act on, and a
      // staying card saying otherwise is wrong rather than merely noisy.
      final lines = patchInstallLines(
        loc,
        decision: const PatchInstallDecision(
          scan: PlannedPatchScan(iniPatches: {'Ellen Fix'}),
        ),
        importedMods: const ['Ellen Fix'],
        patchedInto: const {},
        writeFailures: const [],
        completed: const {'Ellen Fix'},
      );

      expect(lines, isEmpty);
    });

    test('an asset patch whose base arrived says nothing either', () async {
      final lines = patchInstallLines(
        loc,
        decision: const PatchInstallDecision(
          scan: PlannedPatchScan(
            assetPatches: {'Retexture': AssetPatchAssessment(assets: 1)},
          ),
        ),
        importedMods: const ['Retexture'],
        patchedInto: const {},
        writeFailures: const [],
        completed: const {'Retexture'},
      );

      expect(lines, isEmpty);
    });

    test('an asset-only patch is named separately and stays too', () async {
      // Different evidence: this download brought content nothing can load,
      // rather than asking for content it did not bring.
      final lines = linesFor(
        const PatchInstallDecision(
          scan: PlannedPatchScan(
            assetPatches: {'Retexture': AssetPatchAssessment(assets: 1)},
          ),
        ),
        imported: ['Retexture'],
      );

      expect(
          lines.single.title, loc.t('mods.snackbar.import_asset_patch_title'));
      expect(lines.single.stays, isTrue);
      expect(lines.single.repeat?.key, 'asset-patch');
    });

    test('a folder that is simply not a mod does not stay', () async {
      // "May be incomplete" describes a `previews` folder installed on its
      // own. There is nothing for the user to finish, so it can time out.
      final lines = linesFor(
        const PatchInstallDecision(
          scan: PlannedPatchScan(incomplete: {'previews'}),
        ),
        imported: ['previews'],
      );

      expect(lines.single.title, loc.t('mods.snackbar.import_no_ini_title'));
      expect(lines.single.stays, isFalse);
    });

    test('each refusal says which reason it was, in its own sentence naming the patch and the mod', () async {
      // They ask different things of the user: "you picked the wrong mod", "that mod's folder needs sorting out",
      // "pick another, that one is gone".
      final sentences = {
        for (final reason in PatchRefusal.values)
          reason: loc.t(PatchRefused(reason, 'Ellen Maid', file: 'Maid v2.zip').messageKey,
              params: {'patch': 'Ellen Fix', 'mod': 'Ellen Maid', 'file': 'Maid v2.zip'}),
      };

      expect(sentences.values.toSet(), hasLength(PatchRefusal.values.length));
      for (final reason in [PatchRefusal.wrongMod, PatchRefusal.brokenMod, PatchRefusal.goneMod]) {
        expect(sentences[reason], contains('Ellen Maid'), reason: '$reason');
        expect(sentences[reason], isNot(contains('{')), reason: '$reason fills every name it takes');
      }
      expect(sentences[PatchRefusal.brokenBase], contains('Maid v2.zip'));
    });

    test('the install says nothing about a refusal, which asks again instead of installing', () async {
      final lines = patchInstallLines(loc,
          decision: const PatchInstallDecision(
            scan: PlannedPatchScan(),
            refused: {'Ellen Fix': PatchRefused(PatchRefusal.wrongMod, 'Ellen')},
          ),
          importedMods: const [],
          patchedInto: const {},
          writeFailures: const []);

      expect(lines, isEmpty);
    });

    test('a drop that could not ask names the patches it left out, and says nothing when it asked', () async {
      final line = patchNotAskedLine(
        loc,
        const PatchInstallDecision(scan: PlannedPatchScan(), notAsked: ['Ellen Fix', 'Hair Fix']),
      );

      expect(line?.title, 'Not installed: 2 mods look like patches');
      expect(line?.body, 'Ellen Fix, Hair Fix. Drop them again to choose what they patch.');
      expect(patchNotAskedLine(loc, const PatchInstallDecision(scan: PlannedPatchScan())), isNull);
    });

    test('the not-asked card is counted: one mod reads as one, and Ukrainian names the count at 21', () async {
      final one = patchNotAskedLine(loc, const PatchInstallDecision(scan: PlannedPatchScan(), notAsked: ['Ellen Fix']));
      expect(one?.title, 'Not installed: 1 mod looks like a patch');
      expect(one?.body, 'Ellen Fix. Drop it again to choose what it patches.');

      final uk = AppLocalizations(const Locale('uk'));
      await uk.load();
      final many = patchNotAskedLine(
        uk,
        PatchInstallDecision(scan: const PlannedPatchScan(), notAsked: [for (var i = 1; i <= 21; i++) 'Fix $i']),
      );
      expect(many?.title, 'Не встановлено: 21 мод схожий на патч');
    });

    test('a change with no card to look at reports its success', () async {
      // The patch went into somebody else's folder, so there is no new mod to
      // see — and the one thing they need to know is that a copy was saved.
      final lines = patchInstallLines(loc,
          decision: const PatchInstallDecision(scan: PlannedPatchScan()),
          importedMods: const [],
          patchedInto: const {
            'Ellen Fix': InstallIntoMod(modId: 'Ellen', modName: 'Ellen', characterId: 'ellen'),
          },
          writeFailures: const []);

      expect(lines.single.title, loc.t('mods.snackbar.patch_applied_title'));
      expect(lines.single.body, contains('Ellen'));
      expect(lines.single.kind, NotificationKind.done);
      expect(lines.single.characterId, 'ellen', reason: "the target's portrait, not the download's");
      expect(lines.single.repeat?.key, 'patch-applied');
    });

    test('a write that failed is an error about its target', () async {
      final lines = patchInstallLines(loc,
          decision: const PatchInstallDecision(scan: PlannedPatchScan()),
          importedMods: const [],
          patchedInto: const {},
          writeFailures: const [InstallIntoMod(modId: 'Ellen', modName: 'Ellen', characterId: 'ellen')]);

      expect(
          lines.single.title, loc.t('mods.snackbar.patch_write_failed_title'));
      expect(lines.single.kind, NotificationKind.error);
      expect(lines.single.characterId, 'ellen');
    });
  });
}
