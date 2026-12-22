import '../../l10n/app_localizations.dart';
import '../../services/update_apply/update_applier.dart';
import '../../utils/notification_actions.dart';
import '../../utils/notifications.dart';

/// What a write that did not land says, by how it failed: the snapshot, a mod gone, the copy, a reorder left part-way,
/// a folder that could not be read, a folder whose record already has the base meant to go under it, or a layout that
/// could not be settled. A sidecar that can't be saved and a full drive carry How to fix it on [notify]. [mod] is the mod's name.
NotificationLines updateFailureMessage(
  AppLocalizations loc,
  UpdateApplyResult result,
  String mod,
  NotificationCenter notify,
) =>
    switch (result.failure) {
      UpdateApplyFailure.snapshot => NotificationLines(
          loc.t('mods.update_apply.snapshot_failed_title'),
          loc.t('mods.update_apply.snapshot_failed', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [if (result.snapshotNoRoom != null) cantSaveGuideAction(loc, notify)],
        ),
      UpdateApplyFailure.modMissing => NotificationLines(
          loc.t('mods.update_apply.mod_missing_title'),
          loc.t('mods.update_apply.mod_missing', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.copy => NotificationLines(
          loc.t('mods.update_apply.copy_failed_title'),
          loc.t(
            'mods.update_apply.copy_failed',
            params: {'mod': mod, 'message': result.error ?? ''},
          ),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.reorderLeft => NotificationLines(
          loc.t('mods.update_apply.reorder_left_title'),
          loc.t('mods.update_apply.reorder_left', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.unreadable => NotificationLines(
          loc.t('mods.update_apply.unreadable_title'),
          loc.t('mods.update_apply.unreadable', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.recordBlocked => NotificationLines(
          loc.t('mods.update_apply.record_blocked_title'),
          loc.t('mods.update_apply.record_blocked', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [cantSaveGuideAction(loc, notify)],
        ),
      UpdateApplyFailure.diskFull => NotificationLines(
          loc.t('mods.update_apply.disk_full_title'),
          loc.t('mods.update_apply.disk_full', params: {'mod': mod}),
          kind: NotificationKind.error,
          actions: [cantSaveGuideAction(loc, notify)],
        ),
      UpdateApplyFailure.baseUnderRefused => NotificationLines(
          loc.t('mods.update_apply.base_under_refused_title'),
          loc.t('mods.update_apply.base_under_refused', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
      _ => NotificationLines(
          loc.t('mods.update_apply.layout_failed_title'),
          loc.t('mods.update_apply.layout_failed', params: {'mod': mod}),
          kind: NotificationKind.error,
        ),
    };

/// What a write says whose files are in [mod] and whose record could not be saved.
NotificationLines notRecordedMessage(AppLocalizations loc, String mod, NotificationCenter notify, {String? characterId}) =>
    NotificationLines(
      loc.t('mods.update_apply.not_recorded_title'),
      loc.t('mods.update_apply.not_recorded', params: {'mod': mod}),
      kind: NotificationKind.error,
      characterId: characterId,
      actions: [cantSaveGuideAction(loc, notify)],
    );
