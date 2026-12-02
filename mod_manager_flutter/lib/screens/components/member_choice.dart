import 'package:flutter/material.dart';

import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/member_names.dart';
import '../../utils/zzz_characters.dart';
import 'character_tile.dart';
import 'zenith_controls.dart';

/// What a mod of [agent] changes: the whole agent ("All three"), then each member in roster order, as one row of
/// buttons with their tiles (`docs/agent-members.md` §8). [member] is the picked member's id, null for the whole agent.
class MemberChoice extends StatelessWidget {
  const MemberChoice({super.key, required this.agent, required this.member, required this.onChanged});

  final CharacterData agent;
  final String? member;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final initials = ZenithType.of(context).initialsSmall;
    return ZenithSegments<String?>(
      semanticLabel: loc.t('common.members.changes'),
      value: agent.member(member)?.id,
      options: [(null, wholeAgentLabel(loc, agent.members.length)), for (final m in agent.members) (m.id, m.name)],
      leading: (id) =>
          CharacterTile(groupId: agent.id, member: agent.member(id), size: 20, radius: 5, initialsStyle: initials),
      onChanged: onChanged,
    );
  }
}
