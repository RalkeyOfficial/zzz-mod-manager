import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../utils/notifications.dart';
import '../../utils/state_providers.dart';

/// Makes [card] loadout [id]'s Undo card for the set the change [token] names (`docs/loadouts.md` §4, §6).
/// It dismisses the loadout's earlier Undo card, whose set that change replaced, and forgets the set once [card] is gone.
/// Taking a character out raises its card through it.
void holdUndoCard(ProviderContainer container, NotificationHandle card, String id, int token) {
  final cards = container.read(loadoutUndoCardsProvider);
  final earlier = cards[id];
  cards[id] = card;
  earlier?.dismiss();
  forgetUndoWhenGone(container, card, id, token, onGone: () {
    if (cards[id]?.id == card.id) cards.remove(id);
  });
}

/// Drops the kept set [token] names once [card] leaves the stack, by its close, its clock, its Undo, the cap or a newer card, then calls [onGone].
/// Nothing keeps a card's actions once it leaves, so its Undo can't be pressed after that.
void forgetUndoWhenGone(
  ProviderContainer container,
  NotificationHandle card,
  String id,
  int token, {
  void Function()? onGone,
}) {
  late final ProviderSubscription<List<AppNotification>> subscription;
  void check() {
    if (card.isVisible) return;
    subscription.close();
    unawaited(container.read(loadoutsProvider.notifier).forgetUndo(id, token));
    onGone?.call();
  }

  subscription = container.listen<List<AppNotification>>(notificationsProvider, (_, _) => check());
  check();
}
