/// **Installing a patch, for both of the ways a mod gets into the library.**
///
/// A download from the Marketplace and a folder dragged onto the window are the
/// same install once the files exist, and this is the part they share: ask where
/// a patch goes before anything is copied, then perform every write that answer
/// implies once the copy is done.
///
/// **It is two halves because the copy sits between them**, and they have to
/// agree about the same folder:
///
/// - a folder going *into* an existing mod must be taken out of the import, or
///   it lands twice;
/// - an answer that can't be carried out installs nothing and is asked again, so
///   no install falls back to a folder of the patch alone;
/// - nothing may be said or written about a mod the import did not create.
///
/// The one thing the two entry points do not share is the patch's own identity:
/// a Marketplace download knows which mod page and file it is, and a hand-
/// dragged folder has none. Both record the files they wrote; only the first can be checked for updates — see [PatchIdentity].
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../models/mod_download.dart';
import '../../services/api_service.dart';
import '../../services/folder_contents.dart';
import '../../services/library_file_index.dart';
import '../../services/log/confirmations.dart';
import '../../services/log/logger.dart';
import '../../services/origin_write.dart';
import '../../services/patch_destination_ranking.dart';
import '../../services/patch_detection.dart';
import '../../services/patch_placement.dart';
import '../../services/patch_record.dart';
import '../../services/patch_refusal.dart';
import '../../services/patch_scan.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/writes_in_flight.dart';
import '../../utils/notifications.dart';
import '../../utils/zzz_characters.dart';
import 'import_selection_dialog.dart';
import 'named_base_flow.dart';
import 'patch_install_prompt.dart';

export '../../services/patch_record.dart' show PatchIdentity;
export '../../services/patch_refusal.dart' show PatchRefusal, PatchRefused;

/// The mods [plan] is about to create, in the shape the copy will create them.
///
/// A `separate` install makes one mod per folder, named after it; a `combined`
/// one makes a single mod whose subfolders are named after each source — the
/// same names `importMods` and `importCombinedMod` produce, which is what keeps
/// a pre-import answer and a post-import one about the same folder in agreement.
///
/// [names] maps a source folder to the name the import review gave its mod, where that is not the folder's own.
List<PlannedMod> plannedMods(ImportPlan plan, List<String> folders, {Map<String, String> names = const {}}) =>
    plan.combine
        ? [
            PlannedMod(
              name: plan.combinedName,
              sources: {
                for (final dir in folders) dir: path.basename(dir),
              },
            ),
          ]
        : [
            for (final dir in folders)
              PlannedMod(name: names[dir] ?? path.basename(dir), sources: {dir: ''}),
          ];

/// One patch write the install has worked out and not yet performed.
class PatchWrite {
  const PatchWrite({
    required this.into,
    required this.source,
    required this.incoming,
    required this.existing,
    required this.placement,
  });

  final InstallIntoMod into;
  final Directory source;
  final FolderContents incoming;
  final FolderContents existing;
  final PatchPlacement placement;
}

/// Everything the patch question settled, before anything is copied.
class PatchInstallDecision {
  const PatchInstallDecision({
    required this.scan,
    this.destinations = const <String, PatchDestination>{},
    this.writes = const <String, PatchWrite>{},
    this.refused = const <String, PatchRefused>{},
    this.notAsked = const <String>[],
    this.notAskedFolders = const <String>{},
  });

  /// What both patch rules concluded about the mods this import will create.
  final PlannedPatchScan scan;

  /// What the user answered, per planned mod name. Empty when nothing was asked.
  final Map<String, PatchDestination> destinations;

  /// The writes to perform after the copy, per planned mod name.
  final Map<String, PatchWrite> writes;

  /// The answers that can't be carried out, per planned mod name. Any at all means nothing may be installed: the
  /// question is asked again with these on it.
  final Map<String, PatchRefused> refused;

  /// The patch-shaped mods whose question could not be asked, by planned name. Nothing of them is installed.
  final List<String> notAsked;

  /// The source folders of [notAsked].
  final Set<String> notAskedFolders;

  /// Whether [folder] must be left out of the import: its contents are going into a mod that already exists, so no
  /// new folder is created for it, or nobody could be asked where its patch goes.
  ///
  /// [names] is the import review's name for a folder's mod, where it is not the folder's own.
  bool excludes(String folder, {Map<String, String> names = const {}}) =>
      notAskedFolders.contains(folder) || writes.containsKey(names[folder] ?? path.basename(folder));

  /// What the user said each new folder patches, where they said. Only the
  /// new-folder destination has one; the other answer *is* the destination.
  Map<String, ModDownload> get namedBases => <String, ModDownload>{
        for (final entry in destinations.entries)
          if (entry.value case InstallAsNewMod(base: final base?))
            entry.key: base,
      };
}

/// Fetches the mod a patch applies to and writes it into that patch's folder,
/// **base first, then the patch back on top**. True when the folder now holds
/// both.
///
/// A seam because the download needs a context and a progress dialog, and this
/// file's job is to decide *what* happens rather than to run it. Absent means
/// naming the base only records it — the behaviour before an install existed.
typedef BaseInstaller = Future<bool> Function(
  String modName,
  ModDownload base,
  GbFile file,
);

/// Raises the destination prompt. A seam so the phases can be tested without
/// driving a modal.
typedef PatchDestinationPrompt = Future<Map<String, PatchDestination>?>
    Function(
  BuildContext context, {
  required List<PatchInstallSubject> subjects,
  required List<ModInfo> library,
  bool combined,
});

/// **Phase one: both patch rules, and the question they raise, before the copy.**
///
/// The answer exists as soon as the folders do, and asking here is the whole
/// difference between offering a destination and warning about a folder the user
/// then has to go and find again.
///
/// Returns **null when the user declined the install** — a patch with nothing to
/// patch is a folder they may well not want, and this is the last point at which
/// nothing has been written.
///
/// **It asks until the answer can be carried out.** An answer refused by [resolvePatchDestinations] reopens the
/// window on the answers given, with the reason on the refused one, so the decision it returns refuses nothing.
///
/// [patchModId] is the download's own mod page, when it has one; a hand-dragged
/// folder simply has none. The page may be named as what the patch applies to,
/// as a fix file on its base's own page is: only the patch's own file is
/// refused, which [preparePatchQuestion] takes as `patchFileId`.
///
/// [patchRequirements] is what that page's author declared it needs. A
/// requirement linking a mod page is sometimes the mod being patched, and where
/// the library holds that mod it goes to the top of the destinations with the
/// author's own words on it. It is never an answer — see [GbRequirement].
Future<PatchInstallDecision?> decidePatchInstall(
  BuildContext context, {
  required ImportPlan plan,
  required List<String> folders,
  required String modsPath,
  int? patchModId,
  List<GbRequirement> patchRequirements = const <GbRequirement>[],
  PatchDestinationPrompt prompt = showPatchInstallPrompt,
  Map<String, String> names = const {},
}) async {
  // Scoped by the import picker, which is what decides where one resulting mod
  // ends and the next begins: judged folder by folder, an ordinary mod that
  // ships its textures in one folder and its `.ini` in another reads as a patch.
  final planned = plannedMods(plan, folders, names: names);
  final scan = await scanPlannedMods(planned);
  if (scan.patchShaped.isEmpty) return PatchInstallDecision(scan: scan);

  var previous = const <String, PatchDestination>{};
  var refusals = const <String, PatchRefused>{};
  while (true) {
    final question = await preparePatchQuestion(
      scan: scan,
      combined: plan.combine,
      modsPath: modsPath,
      patchModId: patchModId,
      patchRequirements: patchRequirements,
      previous: previous,
      refusals: refusals,
    );

    // **Unable to ask is neither declined nor answered.** The scan is disk I/O and the caller's context can be gone
    // by the time it finishes. Cancelling would throw away the whole drop because a tab was switched, and installing
    // the patches as mods of their own makes folders that do nothing in the game; so the rest installs and the
    // patches are left out, which the caller says.
    if (!context.mounted) {
      final patches = scan.patchShaped.toSet();
      return PatchInstallDecision(
        scan: scan,
        notAsked: [for (final mod in planned) if (patches.contains(mod.name)) mod.name],
        notAskedFolders: {
          for (final mod in planned)
            if (patches.contains(mod.name)) ...mod.sources.keys,
        },
      );
    }

    final answered = await prompt(
      context,
      subjects: question.subjects,
      library: question.library,
      combined: question.combined,
    );
    logPatchAnswer(question, answered);
    if (answered == null) return null;

    final decision = await resolvePatchDestinations(
      scan: scan,
      destinations: answered,
      folders: folders,
      modsPath: modsPath,
      names: names,
    );
    if (decision.refused.isEmpty) return decision;
    previous = answered;
    refusals = decision.refused;
  }
}

/// What the patch prompt shows, read at the moment it opens.
class PatchQuestion {
  const PatchQuestion({
    required this.scan,
    required this.subjects,
    required this.library,
    required this.combined,
    required this.ranked,
  });

  final PlannedPatchScan scan;
  final List<PatchInstallSubject> subjects;
  final List<ModInfo> library;
  final bool combined;

  /// How the ranking placed each library folder, per planned mod name, for the log of the answer.
  final Map<String, List<DestinationRank>> ranked;
}

/// Reads what the patch prompt for [scan]'s patch-shaped mods offers: the library and each patch's likeliest
/// destinations. Shared by the drop's import and a waiting download's answer, so the two offer the same.
///
/// [library] is for a question asked outside an install, where the library the app holds is current.
/// [previous] and [refusals] are for a question asked again after an answer could not be carried out, per planned
/// mod name: the window opens on them.
Future<PatchQuestion> preparePatchQuestion({
  required PlannedPatchScan scan,
  required bool combined,
  required String modsPath,
  int? patchModId,
  int? patchFileId,
  List<GbRequirement> patchRequirements = const <GbRequirement>[],
  List<ModInfo>? library,
  Map<String, PatchDestination> previous = const <String, PatchDestination>{},
  Map<String, PatchRefused> refusals = const <String, PatchRefused>{},
}) async {
  // **Read here rather than handed in** for an install, and after the scan has established there is something to ask about,
  // so an ordinary install pays nothing for it. See [_libraryNow]: what this prompt lists has to be the library as it is when the prompt opens.
  library ??= await _libraryNow();

  // Only where a library destination is on offer at all: a combined install
  // does not get that choice, so the walk would have no reader.
  final ranked = combined
      ? const <String, List<DestinationRank>>{}
      : await rankPatchDestinations(
          scan: scan,
          library: library,
          modsPath: modsPath,
          patchRequirements: patchRequirements,
        );

  return PatchQuestion(
    scan: scan,
    subjects: [
      for (final name in scan.patchShaped)
        PatchInstallSubject(
          modName: name,
          patchModId: patchModId,
          patchFileId: patchFileId,
          kind: scan.assetPatches.containsKey(name) ? PatchKind.assets : PatchKind.references,
          destinations: ranked[name] ?? const <DestinationRank>[],
          missingFiles: patchFilesNamed(scan.contents[name] ?? FolderContents.empty, assets: scan.assetPatches.containsKey(name)),
          previous: previous[name],
          refused: refusals[name],
        ),
    ],
    library: library,
    combined: combined,
    ranked: ranked,
  );
}

/// What the patch window lists under its disclosure, lower-cased basenames sorted:
/// for a patch by its `.ini`, what that `.ini` asks for and [contents] does not carry; for a patch of game files alone ([assets]), those files.
List<String> patchFilesNamed(FolderContents contents, {required bool assets}) => patchWindowNames(assets
    ? contents.files.where(isGameAsset)
    : assessPatchShape(
        references: contents.references,
        files: contents.files,
        directories: contents.directories,
        hasIni: contents.hasIni,
      ).missing);

/// [paths] as the patch window lists them: lower-cased basenames, each once, sorted.
List<String> patchWindowNames(Iterable<String> paths) =>
    {for (final file in paths) path.basename(file).toLowerCase()}.toList()..sort();

/// Logs the patch prompt's answer where it is consumed: a decline as loudly as an accept, and per subject where it
/// went and how the ranking had placed that folder — the only evidence that will ever accumulate about whether the
/// ordering in `docs/patch-destinations.md` is worth having.
void logPatchAnswer(PatchQuestion question, Map<String, PatchDestination>? answered) {
  if (answered == null) {
    logConfirmation('patch.install', accepted: false, subject: question.scan.patchShaped.join(', '));
    return;
  }
  for (final entry in answered.entries) {
    final into = entry.value;
    final order = question.ranked[entry.key] ?? const <DestinationRank>[];
    logConfirmation('patch.destination',
        accepted: true,
        subject: entry.key,
        fields: {
          'destination': into is InstallIntoMod ? into.modName : 'new folder',
          if (into is InstallIntoMod) 'rank_of_choice': order.indexWhere((r) => r.modId == into.modId) + 1,
          if (into is InstallAsNewMod) 'base_named': into.base != null,
        });
  }
}

/// The drop's import after its patch answer, before the copy: takes the folders [decision] leaves out of [folders] (one
/// going into a mod that exists, or a patch nobody could be asked about) and raises the card naming the patches left
/// out that way.
///
/// [notify] is the center captured before the scan, since the page is gone when the window could not be asked.
/// [names] is the import review's name for a folder's mod, where it is not the folder's own.
void leavePatchesOutOfDrop(
  AppLocalizations loc,
  NotificationCenter notify,
  PatchInstallDecision decision,
  List<String> folders, {
  Map<String, String> names = const {},
}) {
  if (patchNotAskedLine(loc, decision) case final line?) notify.warning(line.title, body: line.body);
  folders.removeWhere((folder) => decision.excludes(folder, names: names));
}

/// What a drop says about the patches it left out because its window could not be asked; null when there were none.
NotificationLines? patchNotAskedLine(AppLocalizations loc, PatchInstallDecision decision) => decision.notAsked.isEmpty
    ? null
    : NotificationLines(
        loc.plural('mods.snackbar.patch_not_asked_title', decision.notAsked.length,
            params: {'count': '${decision.notAsked.length}'}),
        loc.plural('mods.snackbar.patch_not_asked_body', decision.notAsked.length,
            params: {'mods': decision.notAsked.join(', ')}),
      );

/// The library as it is **on disk, at the moment the prompt opens**.
///
/// Read past `libraryProvider` rather than out of it, and that is not a doubt
/// about the provider: this question is asked **in the middle of the install
/// that changes the answer**, before anything invalidates the library. The
/// folder the patch belongs in can be one the same archive unpacked seconds
/// ago, and a patch installed straight after the mod it patches was offered
/// every folder in the library **except that one**.
///
/// One read of the library's folders, without the in-game keys a full scan adds,
/// and only for an install that has something to ask.
///
/// Empty when the library cannot be read, and the prompt says so out loud
/// rather than falling back to an older list — being offered a folder that is
/// no longer there is worse than not being offered one.
Future<List<ModInfo>> _libraryNow() async {
  try {
    return await ApiService.getMods();
  } catch (e) {
    Logger('install').warning('could not read the library for the patch prompt',
        error: e);
    return const <ModInfo>[];
  }
}

/// Puts each patch's likeliest destinations first, per patch-shaped mod.
///
/// Composition only: the walk is `library_file_index.dart`, the order is
/// `patch_destination_ranking.dart`, and the one judgement made here is that a
/// **library folder** answers for an author's requirement when that folder's
/// recorded origin is the mod the author linked. An untracked folder can never
/// match one, which is correct — nothing says what it is.
///
/// Runs before the prompt opens rather than inside it, so the dialog stays a
/// widget that renders what it is given.
Future<Map<String, List<DestinationRank>>> rankPatchDestinations({
  required PlannedPatchScan scan,
  required List<ModInfo> library,
  required String modsPath,
  List<GbRequirement> patchRequirements = const <GbRequirement>[],
}) async {
  if (library.isEmpty || scan.patchShaped.isEmpty) {
    return const <String, List<DestinationRank>>{};
  }

  final names = await readLibraryFileNames(
    modIds: [for (final mod in library) mod.id],
    modsPath: modsPath,
  );

  final declared = <int>{
    for (final requirement in patchRequirements)
      if (requirement.modId != null) requirement.modId!,
  };
  final required = <String>{
    for (final mod in library)
      // **Any layer the folder holds**, not only what it is: a mod the patch's
      // page names is "already installed" whether it sits at the bottom of some
      // folder or was written into one.
      if (mod.origin?.trackable
              .any((download) => declared.contains(download.modId)) ??
          false)
        mod.id,
  };

  return <String, List<DestinationRank>>{
    for (final name in scan.patchShaped)
      name: rankDestinations(
        fingerprint: destinationFingerprint(
          scan.contents[name] ?? FolderContents.empty,
        ),
        libraryFiles: names,
        requiredMods: required,
      ),
  };
}

/// What the answers mean for the copy that is about to run.
///
/// Every write is resolved **before** anything is copied, so an answer that can't be carried out installs nothing:
/// any [PatchInstallDecision.refused] sends the question back to the user with its reason.
Future<PatchInstallDecision> resolvePatchDestinations({
  required PlannedPatchScan scan,
  required Map<String, PatchDestination> destinations,
  required List<String> folders,
  required String modsPath,
  Map<String, String> names = const {},
}) async {
  final sourceOfPlanned = <String, String>{
    for (final dir in folders) names[dir] ?? path.basename(dir): dir,
  };

  final writes = <String, PatchWrite>{};
  final refused = <String, PatchRefused>{};
  for (final entry in destinations.entries) {
    if (entry.value is! InstallIntoMod) continue;
    final into = entry.value as InstallIntoMod;
    final source = sourceOfPlanned[entry.key];
    if (source == null) continue;

    final outcome = await _planPatchWrite(
      source: Directory(source),
      modsPath: modsPath,
      into: into,
    );
    if (outcome.write case final write?) {
      writes[entry.key] = write;
    } else {
      refused[entry.key] = PatchRefused(outcome.refusal!, into.modName);
    }
  }

  return PatchInstallDecision(
    scan: scan,
    destinations: destinations,
    writes: writes,
    refused: refused,
  );
}

/// Works out where a patch's files would land, or **why they cannot**.
Future<({PatchWrite? write, PatchRefusal? refusal})> _planPatchWrite({
  required Directory source,
  required String modsPath,
  required InstallIntoMod into,
}) async {
  final target = Directory(path.join(modsPath, into.modId));
  final incoming = await readFolderContents(source);
  final existing = await target.exists() ? await readFolderContents(target) : null;
  final check = checkPatchPlacement(incoming: incoming, existing: existing);
  final placement = check.placement;
  if (placement == null) return (write: null, refusal: check.refusal);

  return (
    write: PatchWrite(
      into: into,
      source: source,
      incoming: incoming,
      existing: existing!,
      placement: placement,
    ),
    refusal: null,
  );
}

/// **Phase two: every write the answers imply, once the copy has run.**
///
/// Two kinds, and they act on different mods. A patch going into an existing mod
/// is written **update-shaped** — deactivate, snapshot, place, reactivate —
/// because it overwrites a folder the user is already using and the snapshot is
/// the only way back. A patch that became a folder of its own is only *marked*,
/// which is the one thing that outlives the warning.
///
/// Returns what to tell the user, in the order it should be told. [onPatched] is told each existing mod a patch was
/// written into, or failed to be, so its cached in-game keys are read again. [onPatchedInto] is told only the ones it
/// was written into, so their session verdicts are dropped (`forgetUpdateCheck`): a verdict names the folder's
/// layers, and the patch changed them.
Future<List<NotificationLines>> applyPatchInstall(
  AppLocalizations loc, {
  required PatchInstallDecision decision,
  required Iterable<String> importedMods,
  required String modsPath,
  required UpdateApplier applier,
  required OriginWriter amend,
  PatchIdentity? patch,
  BaseInstaller? installBase,
  void Function(String modId)? onPatched,
  void Function(String modId)? onPatchedInto,

  /// Runs each write into an existing mod, so the app knows that mod's folder is being written
  /// (`whileWritingMod`). Without it the write just runs.
  Future<UpdateApplyResult> Function(String modId, Future<UpdateApplyResult> Function() write)? whileWriting,
}) async {
  final patchedInto = <String, InstallIntoMod>{};
  final writeFailures = <InstallIntoMod>[];
  final guard = whileWriting ?? (_, write) => write();

  for (final entry in decision.writes.entries) {
    final write = entry.value;
    // The record is written inside the same guard as the files, so the folder reads as being written until both are.
    final result = await guard(write.into.modId, () async {
      final applied = await applier.applyPatchInto(
        modName: write.into.modId,
        modFolder: Directory(path.join(modsPath, write.into.modId)),
        source: write.source,
        incoming: write.incoming,
        existing: write.existing,
        placement: write.placement,
      );
      if (!applied.success) return applied;
      // Recorded on top of the target with the files it actually wrote, in the target's paths, under the uid its kept copies are filed by.
      // A dragged folder has no mod page, so its layer has no id and is named after what it was dropped as; its file list is what lets a base update put it back.
      await amend(
        write.into.modId,
        (current) => withAppliedPatch(
          current,
          (patch?.layer ?? ModDownload(name: entry.key)).copyWith(uid: applied.layerUid, files: applied.writtenFiles),
        ),
      );
      return applied;
    });
    // A failed copy may have changed the folder part-way, so the keys are read again either way.
    onPatched?.call(write.into.modId);
    if (!result.success) {
      writeFailures.add(write.into);
      continue;
    }
    onPatchedInto?.call(write.into.modId);
    patchedInto[entry.key] = write.into;
  }

  // The scan ran against what the install *planned*, and a folder that already
  // existed was skipped rather than replaced — so nothing may be said or
  // written about a mod that is not actually here.
  final imported = importedMods.toSet();
  final namedBases = decision.namedBases;
  for (final name in decision.scan.patchShaped) {
    if (!imported.contains(name)) continue;
    // A sidecar write, counted so closing the app waits for it.
    await WritesInFlight.shared.track(() => amend(
          name,
          (current) => withPatchShape(current, base: namedBases[name]),
        ));
  }

  // **Recorded first, then fetched.** The companion is written at `user` before
  // the download starts, so a cancelled or failed install leaves the answer the
  // user gave rather than nothing; a successful one upgrades that entry to
  // `exact` on its way past.
  final completed = <String>{};
  if (installBase != null) {
    for (final entry in decision.destinations.entries) {
      if (!imported.contains(entry.key)) continue;
      if (entry.value
          case InstallAsNewMod(base: final base?, baseFile: final file?)) {
        if (await installBase(entry.key, base, file)) completed.add(entry.key);
      }
    }
  }

  return patchInstallLines(
    loc,
    decision: decision,
    importedMods: importedMods,
    patchedInto: patchedInto,
    writeFailures: writeFailures,
    completed: completed,
  );
}

/// The [BaseInstaller] both import paths use: fetch the mod a patch applies to
/// and write it into that patch's folder, then place the patch back on top.
///
/// **The patch is everything in the folder**, because the import has just created
/// it and put nothing else there. That is what lets this reuse the update's
/// write — the folder is set aside, the base is written as any download is,
/// and the patch goes back onto its layout ([fetchAndWriteNamedBase]).
///
/// No confirmation: the user answered this in the prompt a moment ago, and asking
/// again is asking twice. A cancelled download is not a failure of anything — the
/// patch stays installed and the base stays recorded, exactly as before this
/// existed.
Future<bool> installNamedBase(
  BuildContext context,
  WidgetRef ref, {
  required String modName,
  required String modsPath,
  required ModDownload base,
  required GbFile file,
  String? characterId,
  String? characterMember,
}) async {
  final folder = Directory(path.join(modsPath, modName));
  final contents = await readFolderContents(folder);
  if (contents.files.isEmpty) return false;
  // The download needs a progress dialog and this context is gone. Reporting
  // "not installed" is honest — nothing was — and leaves the warning standing.
  if (!context.mounted) return false;

  return fetchAndWriteNamedBase(
    context,
    ref,
    // The folder exists and its sidecar is written, but nothing has rescanned
    // yet — so this is assembled from what the install already knows rather than
    // read back. Only the id, the name and the portrait are used.
    mod: ModInfo(
      id: modName,
      name: modName,
      characterId: characterId ?? unknownCharacterId,
      characterMember: characterMember,
      isActive: false,
    ),
    // Non-null by construction: this runs only for a base the user named off a
    // mod page, and naming one is what produces the id.
    remoteModId: base.modId!,
    file: file,
    // On-disk spelling: these paths open files.
    patchFiles: contents.actualPaths.values.toList(),
  );
}

/// What an install says about the patches it found, in the order it says it.
///
/// **Only what the user has to act on**, and each as its own card rather than
/// more text under the success: a mod that arrived broken must not read like a
/// mod that arrived.
///
/// The writes' own results come first, so with one write the first line is its
/// result: the drag/drop import turns its Working card into that line.
List<NotificationLines> patchInstallLines(
  AppLocalizations loc, {
  required PatchInstallDecision decision,
  required Iterable<String> importedMods,
  required Map<String, InstallIntoMod> patchedInto,
  required List<InstallIntoMod> writeFailures,

  /// Mods whose base was actually fetched and written in, so the folder works
  /// and there is nothing left to warn about.
  Set<String> completed = const <String>{},
}) {
  final imported = importedMods.toSet();
  final scan = decision.scan;
  // **Silenced by a folder that works, never by an answer about it.** Naming the
  // base suppressed this warning on its own, and the folder still did nothing in
  // the game — with the one sentence that would have said so now gone. Named but
  // not installed (no file they could pick, or a download they cancelled) leaves
  // exactly as much for the user to do as saying nothing did.
  final iniPatches = [
    for (final name in scan.iniPatches)
      if (imported.contains(name) && !completed.contains(name)) name,
  ];

  return <NotificationLines>[
    // **A change the user cannot see reports its success.** The patch went into
    // somebody else's folder, so there is no new card to look at — and the one
    // thing they need to know is that a copy was saved first.
    // Several in a row count on one card, which lists the mods.
    for (final into in patchedInto.values)
      NotificationLines(
        loc.t('mods.snackbar.patch_applied_title'),
        loc.t('mods.snackbar.patch_applied_body',
            params: {'mod': into.modName}),
        kind: NotificationKind.done,
        characterId: into.characterId,
        repeat: NotificationRepeat(
          'patch-applied',
          subjects: [into.modName],
          body: (count) => loc.plural('mods.snackbar.patch_applied_many', count, params: {'count': '$count'}),
        ),
      ),
    if (writeFailures.isNotEmpty)
      NotificationLines(
        loc.t('mods.snackbar.patch_write_failed_title'),
        loc.t('mods.snackbar.patch_write_failed_body',
            params: {'mods': writeFailures.map((m) => m.modName).join(', ')}),
        kind: NotificationKind.error,
        // The target's portrait, not the download's; several targets are no one character.
        characterId: writeFailures.length == 1 ? writeFailures.single.characterId : unknownCharacterId,
      ),
    // Not staying: this one describes a folder that is not a mod at all — a
    // `previews` folder installed on its own — where there is nothing to finish.
    if (scan.incomplete.where(imported.contains) case final mods
        when mods.isNotEmpty)
      NotificationLines(
        loc.t('mods.snackbar.import_no_ini_title'),
        loc.t('mods.snackbar.import_no_ini_body',
            params: {'mods': mods.join(', ')}),
      ),
    // **Only the ones nobody answered for.** A patch whose base mod the user
    // just named in a modal has been told about already, and its card carries
    // the mark; a staying card repeating it is nagging.
    if (iniPatches.isNotEmpty)
      NotificationLines(
        loc.t('mods.snackbar.import_patch_title'),
        loc.t('mods.snackbar.import_patch_body',
            params: {'mods': iniPatches.join(', ')}),
        // The install warnings that must not time out: the mod does not work
        // until the user acts, and this card is raised beside the success line
        // they were actually waiting for.
        stays: true,
      ),
    // Named separately from the `.ini` case because the evidence is different:
    // this download brought content nothing can load, rather than asking for
    // content it did not bring.
    for (final name in scan.assetPatches.keys)
      if (imported.contains(name) && !completed.contains(name))
        NotificationLines(
          loc.t('mods.snackbar.import_asset_patch_title'),
          loc.t('mods.snackbar.import_asset_patch_body',
              params: {'mod': name}),
          stays: true,
          // Several in a row count on one card, which lists the folders.
          repeat: NotificationRepeat(
            'asset-patch',
            subjects: [name],
            body: (count) =>
                loc.plural('mods.snackbar.import_asset_patch_many', count, params: {'count': '$count'}),
          ),
        ),
  ];
}
