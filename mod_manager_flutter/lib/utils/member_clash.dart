import '../models/character_info.dart';
import 'categories.dart';
import 'zzz_characters.dart';

/// Whether [a] and [b] change something in common: the same group, and what they cover overlaps.
/// No member means every member of the agent; an agent without members has none, so its mods always overlap.
bool modsClash(ModInfo a, ModInfo b) {
  if (libraryGroupOf(a.characterId) != libraryGroupOf(b.characterId)) return false;
  final ma = a.characterMember, mb = b.characterMember;
  return ma == null || mb == null || ma == mb;
}

/// Whether turning [turningOn] on needs the popup: it switches off a mod that covers something else than it does.
bool switchOffAsks(ModInfo turningOn, Iterable<ModInfo> switchedOff) =>
    switchedOff.any((other) => other.characterMember != turningOn.characterMember);

/// The mods of [library] whose ids are in [ids], in library order: what `modsToSwitchOff` names, for [switchOffAsks].
List<ModInfo> modsByIds(Iterable<ModInfo> library, Set<String> ids) => [
  for (final m in library) if (ids.contains(m.id)) m,
];

typedef MemberLook = ({CharacterMember member, List<ModInfo> now, List<ModInfo> after});

/// One row per member of [turningOn]'s agent, in roster order. [movedFrom] is the mod as it is before a move, which
/// counts in "now".
List<MemberLook> memberClashView(
  List<ModInfo> library,
  ModInfo turningOn,
  Set<String> switchOff, {
  ModInfo? movedFrom,
}) {
  bool covers(ModInfo mod, CharacterMember m) => mod.characterMember == null || mod.characterMember == m.id;
  final group = libraryGroupOf(turningOn.characterId);
  final on = [
    for (final mod in library)
      if (mod.isActive && mod.id != turningOn.id && libraryGroupOf(mod.characterId) == group) mod,
    if (movedFrom != null) movedFrom,
  ];
  return [
    for (final m in membersOf(turningOn.characterId))
      (
        member: m,
        now: [for (final mod in on) if (covers(mod, m)) mod],
        after: [
          for (final mod in on) if (covers(mod, m) && !switchOff.contains(mod.id) && mod.id != movedFrom?.id) mod,
          if (covers(turningOn, m)) turningOn,
        ],
      ),
  ];
}
