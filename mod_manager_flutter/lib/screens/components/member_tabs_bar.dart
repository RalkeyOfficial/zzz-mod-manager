import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/button_feedback.dart';
import '../../core/palette.dart';
import '../../core/type_scale.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/member_names.dart';
import '../../utils/member_tabs.dart';
import '../../utils/state_providers.dart';
import '../../utils/zzz_characters.dart';
import 'character_tile.dart';
import 'zenith_controls.dart';

/// The row of tiles under the header of an agent with members: Everything, the whole agent, then each member, each
/// with its mod count and what it wears now (`docs/library-screen.md` §18). Pressing a tile shows its mods.
///
/// Takes the agent rather than reading the roster, so its members' names and labels come from what it is given.
class MemberTabsBar extends ConsumerWidget {
  const MemberTabsBar({super.key, required this.agent});

  final CharacterData agent;

  /// The narrowest a tile other than Everything gets before the row wraps, the board's `flex-basis`.
  static const double minTileWidth = 150;
  static const double gap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = ref.watch(memberTilesProvider);
    final current = ref.watch(currentMemberTabProvider);

    MemberTabTile tileFor(MemberTile tile) => MemberTabTile(
      key: ValueKey(tile.tab),
      agent: agent,
      tile: tile,
      selected: tile.tab == current,
      onTap: () => pickMemberTab(ProviderScope.containerOf(context, listen: false), agent.id, tile.tab),
    );

    return ColoredBox(
      color: ZenithPalette.of(context).ground,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 14, 28, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The board's flex-wrap: as many tiles to a line as fit, Everything at the width its words take and the
            // others at their basis; each line's tiles but Everything then share its width.
            final lines = <List<MemberTile>>[];
            var used = 0.0;
            for (final tile in tiles) {
              final width = tile.tab.kind == MemberTabKind.everything
                  ? tileFor(tile).naturalWidth(context)
                  : minTileWidth;
              if (lines.isEmpty || used + gap + width > constraints.maxWidth) {
                lines.add([tile]);
                used = width;
              } else {
                lines.last.add(tile);
                used += gap + width;
              }
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                for (final line in lines)
                  Row(
                    spacing: gap,
                    children: [
                      for (final tile in line)
                        if (tile.tab.kind != MemberTabKind.everything)
                          Expanded(child: tileFor(tile))
                        // Alone on a line narrower than its words, Everything takes the line and cuts them short.
                        else if (line.length == 1)
                          Flexible(child: tileFor(tile))
                        else
                          tileFor(tile),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One tile of [MemberTabsBar].
class MemberTabTile extends StatelessWidget {
  const MemberTabTile({
    super.key,
    required this.agent,
    required this.tile,
    required this.selected,
    required this.onTap,
  });

  final CharacterData agent;
  final MemberTile tile;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final tab = tile.tab;
    final everything = tab.kind == MemberTabKind.everything;
    final name = memberTabName(loc, agent, tab);
    final (:line, :worn) = _line(loc);
    // Everything sizes to its words and the others share the line's width; any of them cuts its words short when
    // the room runs out.
    final nameAndDot = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _dotGap,
      children: [
        Flexible(
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _nameStyle(context)),
        ),
        if (tile.hasUpdate) const UpdateDot(),
      ],
    );
    final nameRow = Row(
      mainAxisSize: everything ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: _countGap,
      children: [
        if (everything)
          Flexible(child: nameAndDot)
        else
          Expanded(child: Align(alignment: Alignment.centerLeft, child: nameAndDot)),
        Text('${tile.count}', style: _countStyle(context)),
      ],
    );
    final lineRow = Row(
      mainAxisSize: everything ? MainAxisSize.min : MainAxisSize.max,
      spacing: _diamondGap,
      children: [
        if (worn) const AccentDiamond(),
        Flexible(
          child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: _lineStyle(context, worn)),
        ),
      ],
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 2,
      children: [nameRow, lineRow],
    );

    const radius = BorderRadius.all(Radius.circular(11));
    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: BorderSide(color: selected ? Color.lerp(palette.card, palette.accent, 0.5)! : palette.outline),
    );
    final face = CharacterTile(
      groupId: everything ? unknownCharacterId : agent.id,
      member: agent.member(tab.member),
      icon: everything ? Icons.grid_view_rounded : null,
      size: _faceSize,
      radius: 9,
      initialsStyle: ZenithType.of(context).initialsMedium,
    );
    final body = KeyboardFocusRing(
      shape: const RoundedRectangleBorder(borderRadius: radius),
      child: Material(
        color: selected ? Color.lerp(palette.card, palette.accent, 0.11)! : palette.card,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: selected ? Colors.transparent : palette.rowHover,
          child: SizedBox(
            height: 58,
            child: Padding(
              padding: EdgeInsets.only(left: _padLeft, right: _padRight),
              child: Row(
                mainAxisSize: everything ? MainAxisSize.min : MainAxisSize.max,
                spacing: _faceGap,
                children: [face, if (everything) Flexible(child: words) else Expanded(child: words)],
              ),
            ),
          ),
        ),
      ),
    );

    final tip = _tooltip(loc);
    final labelled = Semantics(
      container: true,
      button: true,
      selected: selected,
      label: loc.plural(
        'library.members.tile_aria',
        tile.count,
        params: {'name': name, 'count': '${tile.count}', 'what': _spoken(loc, line)},
      ),
      excludeSemantics: true,
      onTap: onTap,
      child: body,
    );
    return tip == null ? labelled : Tooltip(message: tip, child: labelled);
  }

  static const double _faceSize = 34;
  static const double _faceGap = 10;
  static const double _padLeft = 10;
  static const double _dotGap = 6;
  static const double _countGap = 10;
  static const double _diamondGap = 7;
  double get _padRight => tile.tab.kind == MemberTabKind.everything ? 16 : 12;

  TextStyle? _nameStyle(BuildContext context) => Theme.of(context).textTheme.bodyMedium?.copyWith(
    color: ZenithPalette.of(context).text,
    fontWeight: FontWeight.w600,
  );

  TextStyle _countStyle(BuildContext context) =>
      ZenithType.of(context).monoSmall.copyWith(color: ZenithPalette.of(context).text3, fontWeight: FontWeight.w500);

  TextStyle? _lineStyle(BuildContext context, bool worn) {
    final palette = ZenithPalette.of(context);
    return Theme.of(context).textTheme.bodySmall?.copyWith(color: worn ? palette.textProse : palette.text3);
  }

  /// The width this tile draws at when it takes the width of its words, as Everything does: its padding and face,
  /// then the wider of its two lines.
  double naturalWidth(BuildContext context) {
    final loc = context.loc;
    final (:line, :worn) = _line(loc);
    double measure(String words, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: words, style: DefaultTextStyle.of(context).style.merge(style)),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final nameRow =
        measure(memberTabName(loc, agent, tile.tab), _nameStyle(context)) +
        (tile.hasUpdate ? _dotGap + UpdateDot.size : 0) +
        _countGap +
        measure('${tile.count}', _countStyle(context));
    final lineRow = (worn ? AccentDiamond.size + _diamondGap : 0) + measure(line, _lineStyle(context, worn));
    return (_padLeft + _faceSize + _faceGap + math.max(nameRow, lineRow) + _padRight).ceilToDouble();
  }

  /// What a screen reader hears for the line under the name: how many are on for Everything, which mods are on for
  /// the whole agent, and what a member wears, or "none active" and "default look" in lower case.
  String _spoken(AppLocalizations loc, String line) {
    final wearing = tile.wearing;
    final mods = _wornNames(loc);
    return switch (tile.tab.kind) {
      MemberTabKind.everything => line,
      MemberTabKind.whole =>
        wearing.isEmpty
            ? loc.t('library.members.aria_none_active')
            : loc.plural('library.members.aria_on', wearing.length, params: {'mods': mods}),
      MemberTabKind.member =>
        wearing.isEmpty
            ? loc.t('library.members.aria_default_look')
            : loc.t('library.members.aria_wears', params: {'mods': mods}),
    };
  }

  /// The line under the name: Everything how many are on, the whole agent and a member the first mod it wears with
  /// the rest counted, or what it looks like with none. [worn] is whether that is a mod, drawn after the diamond.
  ({String line, bool worn}) _line(AppLocalizations loc) {
    final wearing = tile.wearing;
    if (tile.tab.kind == MemberTabKind.everything) {
      return (
        line: loc.plural('library.members.active', wearing.length, params: {'count': '${wearing.length}'}),
        worn: false,
      );
    }
    if (wearing.isEmpty) {
      final whole = tile.tab.kind == MemberTabKind.whole;
      return (line: loc.t(whole ? 'library.members.none_active' : 'library.members.default_look'), worn: false);
    }
    return (line: _wornText(loc), worn: true);
  }

  String _wornText(AppLocalizations loc) {
    final wearing = tile.wearing;
    if (wearing.length == 1) return wearing.single.name;
    return loc.t('library.members.wears_more', params: {'mod': wearing.first.name, 'count': '${wearing.length - 1}'});
  }

  String _wornNames(AppLocalizations loc) => namesList(loc, [for (final m in tile.wearing) m.name]);

  /// Every mod the tile wears by name, and for a member wearing only mods for the whole agent, that they are.
  String? _tooltip(AppLocalizations loc) {
    final wearing = tile.wearing;
    if (wearing.isEmpty || tile.tab.kind == MemberTabKind.everything) return null;
    final mods = _wornNames(loc);
    final whole = wholeAgentLabel(loc, agent.members.length, inline: true);
    if (tile.tab.kind == MemberTabKind.whole) {
      return loc.t('library.members.tip_whole', params: {'mods': mods, 'whole': whole});
    }
    if (wearing.every((m) => !tile.tab.shows(m))) {
      return loc.t('library.members.tip_worn_whole', params: {'mods': mods, 'whole': whole});
    }
    return mods;
  }
}

/// What [tab] of [agent] is called: "Everything", the whole agent's word ("All three"), or the member's name.
String memberTabName(AppLocalizations loc, CharacterData agent, MemberTab tab) => switch (tab.kind) {
  MemberTabKind.everything => loc.t('library.members.everything'),
  MemberTabKind.whole => wholeAgentLabel(loc, agent.members.length),
  MemberTabKind.member => agent.member(tab.member)?.name ?? '',
};

/// The title over one group's mods on Everything: whose they are, how many the section shows, and a button to find
/// more for them.
class MemberSectionHead extends StatelessWidget {
  const MemberSectionHead({
    super.key,
    required this.agent,
    required this.tab,
    required this.count,
    required this.onFindMods,
  });

  final CharacterData agent;
  final MemberTab tab;
  final int count;
  final VoidCallback onFindMods;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final whole = tab.kind == MemberTabKind.whole;
    final member = agent.member(tab.member);
    final names = memberNames(loc, agent);
    final meta = whole
        ? loc.plural('library.members.section_whole_meta', count, params: {'count': '$count', 'names': names})
        : loc.plural('library.list.mods', count, params: {'count': '$count'});
    final who = member?.name ?? wholeAgentLabel(loc, agent.members.length, inline: true);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        spacing: 12,
        children: [
          CharacterTile(
            groupId: agent.id,
            member: member,
            size: 34,
            radius: 9,
            initialsStyle: ZenithType.of(context).initialsMedium,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(memberTabName(loc, agent, tab), style: text.titleMedium?.copyWith(color: palette.text)),
                Text(meta, style: text.bodySmall?.copyWith(color: palette.text3)),
              ],
            ),
          ),
          IconButton(
            style: smallButtonStyle(context, iconOnly: true),
            tooltip: loc.t('library.members.section_find', params: {'who': who}),
            icon: const Icon(Icons.explore_outlined),
            onPressed: onFindMods,
          ),
        ],
      ),
    );
  }
}
