import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../models/gamebanana/gamebanana.dart';
import '../../services/api_service.dart';
import '../../services/archive_service.dart';
import '../../services/download/download_job.dart';
import '../../services/download/download_queue.dart';
import '../../services/log/confirmations.dart';
import '../../services/update_apply/update_applier.dart';
import '../../services/update_apply/update_prepare.dart';
import '../../services/update_apply/update_write.dart';
import '../../utils/marketplace_providers.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';
import '../components/extract_failure_message.dart';
import 'archive_password_dialog.dart';
import 'download_with_progress.dart';
import 'import_selection_dialog.dart';
import 'progress_modal.dart';
import 'update_failure_message.dart';

/// Fetches the mod a dropped patch names as its base and writes it into the patch's folder, with the patch put back
/// on top: the one write of a downloaded file that still runs in its own window rather than as a job of the run
/// (`docs/update-runs.md` §9, `docs/applying-updates.md` §6).
///
/// It runs inside an install's finish, which has its own window, so it waits in front of the user: the download and
/// the unpack in the wait modal ([ProgressModal]), the archive's password and its folders asked over it, then the
/// write behind a Working card. The user answered which mod the patch patches a moment before, so nothing else is
/// asked. [patchFiles] is everything in the folder, which the install has just created holding only the patch.
///
/// The order is the update's: download, unpack and preview (`prepareUpdate`), then the snapshot, the clear, the copy
/// and the patch put back (`writeUpdate`). It reads the app's container, never the caller's `ref`, so a write that
/// started finishes and is recorded whether or not the window is still there.
///
/// True when the folder may differ from before: the base was written, or a copy failed after files had moved.
Future<bool> writeNamedBase(
  BuildContext context,
  WidgetRef ref, {
  required ModInfo mod,
  required int remoteModId,
  required GbFile file,
  required List<String> patchFiles,
}) async {
  final loc = context.loc;
  final notify = context.notify;
  final container = ProviderScope.containerOf(context, listen: false);
  void fail(String title, String body, {List<NotificationAction> actions = const []}) =>
      notify.error(title, body: body, characterId: mod.characterId, actions: actions);

  final config = await ApiService.getConfig();
  final modsPath = config['mods_path'] ?? '';
  if (modsPath.isEmpty) {
    fail(
      loc.t('marketplace.install_missing_path_title'),
      loc.t('marketplace.install_missing_path_body'),
      actions: [openSettingsAction(loc, container)],
    );
    return false;
  }
  if (!await Directory(path.join(modsPath, mod.id)).exists()) {
    fail(
      loc.t('mods.update_apply.mod_missing_title'),
      loc.t('mods.update_apply.mod_missing', params: {'mod': mod.name}),
    );
    return false;
  }

  // Over the wait modal, so it asks only while the window this runs from lives.
  Future<PasswordAnswer?> askPassword({required bool failed}) async =>
      context.mounted ? showArchivePasswordDialog(context, modName: mod.name, failed: failed) : null;

  if (!context.mounted) return false;
  final navigator = Navigator.of(context, rootNavigator: true);
  // **One window from the press to the write.** The download's modal stays up through the unpacking and the two
  // folder walks, because closing it there reads as the job having finished.
  final hold = ProgressHold();
  final download = await downloadFileWithProgress(
    context,
    ref,
    file,
    characterId: mod.characterId,
    subject: mod.name,
    hold: hold,
  );
  if (download == null) {
    hold.dispose();
    return false;
  }

  // **Ended on every path**, in the `finally`: the download stays on the panel until the write ends.
  final queue = container.read(downloadQueueProvider.notifier);
  UpdateEnd end = const UpdateDeclined();
  var archiveConsumed = false;
  var openModPage = false;
  Directory? extractRoot;
  NotificationHandle? writing;
  try {
    hold.say(loc.t('marketplace.preparing_unpacking'));
    final request = UpdateRequest(
      mod: mod,
      modsPath: modsPath,
      remoteModId: remoteModId,
      file: file,
      patchFiles: patchFiles,
      asCompanion: true,
      previewSiblings: false,
    );
    var prepared = await _prepareAsking(
      container,
      request,
      download: download,
      modName: mod.name,
      ask: askPassword,
      openModPage: () => openModPage = true,
      queue: queue,
      onUnpacked: (unpacked) {
        archiveConsumed = true;
        extractRoot = unpacked.root;
      },
      onPreviewing: () => hold.say(loc.t('marketplace.preparing_comparing')),
    );
    if (prepared == null) {
      // Declined at the password: the archive has nothing left to be used for.
      await deleteConsumedArchive(download.file);
      return false;
    }

    // Which of the archive's folders is the mod is not something anybody has asked yet. The answer is recorded after
    // the write, so the next update replays it.
    if (prepared case UpdateAsks(question: final FoldersQuestion question)) {
      final FoldersQuestion(:problem, :choices) = question;
      hold.release();
      queue.updateStep(download.seq, UpdateStep.asking);
      if (!context.mounted) return false;
      final picked = await pickUpdateFolders(
        context,
        mod: mod,
        choices: [for (final choice in choices) ImportFolderChoice(path: choice.path, name: choice.name)],
        modsPath: modsPath,
        // The name asked for: the file on disk can carry a suffix a name collision added.
        archiveName: file.file ?? download.result.requestedName ?? path.basename(download.file.path),
      );
      final chosen = picked?.folders;
      logConfirmation('update.layout',
          accepted: chosen != null,
          subject: mod.id,
          fields: {
            'problem': problem.name,
            if (chosen != null) 'folders': [for (final folder in chosen) path.basename(folder)],
          });
      if (chosen == null) return false;
      prepared = await prepareUpdate(
        container,
        request,
        archive: download.file,
        archiveMd5: download.md5,
        foldersAnswer: question.answer(chosen),
      );
    }

    final PreparedFolders ready;
    switch (prepared) {
      case final PreparedFolders folders:
        ready = folders;
      case UpdateUnpackFailed(:final extraction):
        // The archive is kept on purpose: the user can still extract it by hand, and saying where it is turns a dead
        // end into a workaround.
        final lines = extractFailureMessage(
          loc,
          archivePath: download.file.path,
          reason: extraction.failure ?? ExtractFailure.other,
          requiredBytes: extraction.requiredBytes,
          availableBytes: extraction.availableBytes,
          notify: notify,
        );
        fail(lines.title, lines.body, actions: lines.actions);
        end = UpdateFailed(lines.title);
        return false;
      case UpdateNothingToInstall():
        fail(loc.t('marketplace.install_empty_title'), loc.t('marketplace.install_empty_body'));
        end = UpdateFailed(loc.t('marketplace.install_empty_title'));
        return false;
      // The password and the folders question are answered above.
      case UpdateAsks():
        throw StateError('a named base asked a question after the password and the folders were answered');
      case PreparedPatch():
        throw StateError('a named base was prepared as a patch placement');
    }

    // Down immediately before the write, so the wait modal and the Working card never overlap.
    hold.release();
    queue.updateStep(download.seq, UpdateStep.writing);
    // Raised through the captured center, so it ends whether or not the context lasts.
    writing = notify.working(loc.t('mods.update_apply.writing_base_title'), body: mod.name, characterId: mod.characterId);

    final report = await writeUpdate(container, ready, targets: [ready.primary]);
    final result = report.applied.single.result;
    if (!result.success) {
      final lines = updateFailureMessage(loc, result, mod);
      end = UpdateFailed(lines.title);
      final card = writing;
      writing = null;
      card.update(kind: NotificationKind.error, title: lines.title, body: lines.body, characterId: mod.characterId);
      // A failed copy still moved files; every other failure left the folder alone.
      return result.failure == UpdateApplyFailure.copy;
    }
    end = UpdateWritten(mods: [mod.id]);
    return true;
  } catch (e) {
    final title = loc.t('mods.update_apply.failed_title');
    end = UpdateFailed(title);
    final body = '$e';
    final actions = [copyDetailsAction(loc, notify, title: title, body: body)];
    final card = writing;
    writing = null;
    if (card != null) {
      card.update(kind: NotificationKind.error, title: title, body: body, actions: actions);
    } else {
      fail(title, body, actions: actions);
    }
    return false;
  } finally {
    writing?.dismiss();
    // Every path above releases it; a throw between the download and the write would otherwise leave the modal up.
    hold.dispose();
    queue.endUpdate(download.seq, end);
    // After the modal's own close, so the windows it closes are the ones left over the pages.
    if (openModPage) _openInBrowse(navigator, container, remoteModId);
    await deleteExtraction(extractRoot);
    if (archiveConsumed) await deleteConsumedArchive(download.file);
  }
}

/// Open mod page in the password dialog, once the write has ended: every window over the pages closes, the install's
/// own and the Downloads panel included, and the mod's page opens in Browse.
void _openInBrowse(NavigatorState navigator, ProviderContainer container, int modId) {
  container.read(downloadsPanelCloseRequestProvider.notifier).state++;
  if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
  container.read(marketplaceOpenModProvider.notifier).state = modId;
  container.read(destinationProvider.notifier).state = AppDestination.browse;
}

/// Prepares the base, asking for the archive's password when it has one, and again after one that did not open it.
/// The unpack's own listing is what says it has one, before anything is written.
/// Null when the user declined, which is also what Open mod page is, told to [openModPage].
Future<UpdatePrepareResult?> _prepareAsking(
  ProviderContainer container,
  UpdateRequest request, {
  required ForegroundDownload download,
  required String modName,
  required Future<PasswordAnswer?> Function({required bool failed}) ask,
  required void Function() openModPage,
  required DownloadQueue queue,
  required void Function(UpdateUnpacked unpacked) onUnpacked,
  required void Function() onPreviewing,
}) async {
  String? password;
  while (true) {
    queue.updateStep(download.seq, UpdateStep.unpacking);
    final prepared = await prepareUpdate(
      container,
      request,
      archive: download.file,
      archiveMd5: download.md5,
      password: password,
      onUnpacked: onUnpacked,
      onPreviewing: onPreviewing,
    );
    if (prepared is! UpdateAsks || prepared.question is! PasswordQuestion) return prepared;
    queue.updateStep(download.seq, UpdateStep.asking);
    final answer = await ask(failed: (prepared.question as PasswordQuestion).failed);
    if (answer is PasswordOpenModPage) openModPage();
    if (answer is! PasswordGiven) {
      logConfirmation('update.password', accepted: false, subject: modName, dismissed: answer == null);
      return null;
    }
    password = answer.password;
  }
}
