import '../../l10n/app_localizations.dart';
import '../../models/app_notification.dart';
import '../../models/character_info.dart';
import '../../services/update_apply/update_applier.dart';

/// What a write that did not land says, by how it failed: the snapshot, a mod gone, the copy, a reorder left part-way,
/// a folder that could not be read, a folder whose record already has the base meant to go under it, or a layout that
/// could not be settled. A drop's Update it and a named base say it on a card.
NotificationLines updateFailureMessage(
  AppLocalizations loc,
  UpdateApplyResult result,
  ModInfo mod,
) =>
    switch (result.failure) {
      UpdateApplyFailure.snapshot => NotificationLines(
          loc.t('mods.update_apply.snapshot_failed_title'),
          loc.t('mods.update_apply.snapshot_failed', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.modMissing => NotificationLines(
          loc.t('mods.update_apply.mod_missing_title'),
          loc.t('mods.update_apply.mod_missing', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.copy => NotificationLines(
          loc.t('mods.update_apply.copy_failed_title'),
          loc.t(
            'mods.update_apply.copy_failed',
            params: {'mod': mod.name, 'message': result.error ?? ''},
          ),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.reorderLeft => NotificationLines(
          loc.t('mods.update_apply.reorder_left_title'),
          loc.t('mods.update_apply.reorder_left', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.unreadable => NotificationLines(
          loc.t('mods.update_apply.unreadable_title'),
          loc.t('mods.update_apply.unreadable', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
      UpdateApplyFailure.baseUnderRefused => NotificationLines(
          loc.t('mods.update_apply.base_under_refused_title'),
          loc.t('mods.update_apply.base_under_refused', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
      _ => NotificationLines(
          loc.t('mods.update_apply.layout_failed_title'),
          loc.t('mods.update_apply.layout_failed', params: {'mod': mod.name}),
          kind: NotificationKind.error,
        ),
    };
