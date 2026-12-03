import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/palette.dart';
import '../../../core/type_scale.dart';
import '../../../l10n/app_localizations.dart';
import '../../../utils/marketplace_providers.dart';
import '../../../utils/member_names.dart';
import '../../../utils/zzz_characters.dart';
import '../../shell/keycap.dart';
import '../character_tile.dart' show CharacterTile;

/// "Show Sunbringer mods for", under the picker's search: Everything, the whole agent with the group mark, and each
/// member GameBanana has a category for, in [agent]'s order (`docs/agent-members.md` §9). [member] is the pick now,
/// null for Everything; a pick goes to [onPick].
///
/// The step takes the keyboard as one stop: ← and → move the hot option and Enter or Space picks it.
class MembersStep extends StatefulWidget {
  const MembersStep({
    super.key,
    required this.agent,
    required this.tree,
    required this.character,
    required this.member,
    required this.onPick,
    this.focusNode,
  });

  /// The agent whose members are offered, given rather than looked up, so any agent can be shown.
  final CharacterData agent;
  final CharacterSkinsTree tree;

  /// The agent's GameBanana category, whose name the title reads and under which the member categories are found.
  final MarketplaceCharacter character;
  final MarketplaceMember? member;
  final ValueChanged<MarketplaceMember?> onPick;
  final FocusNode? focusNode;

  /// Whether picking [agent], filed under [agentCategoryId], asks which of its members: it lists members and
  /// GameBanana has member categories under it.
  static bool offered(CharacterData agent, CharacterSkinsTree tree, int agentCategoryId) =>
      agent.members.isNotEmpty && tree.memberCategories(agentCategoryId).isNotEmpty;

  @override
  State<MembersStep> createState() => _MembersStepState();
}

/// One option of the step: the member it filters by (null for Everything), its word and its face.
typedef _StepOption = ({MarketplaceMember? value, String label, Widget face});

/// Between the parts of the step's hint, the board's `.hint` gap.
const double _hintGap = 6;

/// A translated [sentence] as a row of its parts [_hintGap] apart, as the board lays out its hint: each `{name}` in
/// [parts] as its widget, and the words between them trimmed, in [style].
Widget _hintRow(String sentence, Map<String, Widget> parts, TextStyle style) => Row(
  mainAxisSize: MainAxisSize.min,
  spacing: _hintGap,
  children: [
    for (final span in placeholderSentence(sentence, {
      for (final MapEntry(:key, :value) in parts.entries) key: WidgetSpan(child: value),
    }))
      if (span is WidgetSpan)
        span.child
      else if ((span as TextSpan).text!.trim() case final words when words.isNotEmpty)
        Text(words, maxLines: 1, style: style),
  ],
);

class _MembersStepState extends State<MembersStep> {
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode(debugLabel: 'members step'));

  bool _focused = false;

  /// The option ← and → have moved to, as an index into [_options]; null starts on the pick.
  int? _hot;

  @override
  void didUpdateWidget(MembersStep old) {
    super.didUpdateWidget(old);
    if (old.member != widget.member || old.character != widget.character) _hot = null;
  }

  @override
  void dispose() {
    _ownFocus?.dispose();
    super.dispose();
  }

  /// Everything (null), the whole agent, then each member with a category.
  List<_StepOption> _options(AppLocalizations loc) {
    final palette = ZenithPalette.of(context);
    final agent = widget.agent;
    final categories = widget.tree.memberCategoriesOf(agent, widget.character.id);
    final initials = ZenithType.of(context).initialsSmall;
    Widget tile({CharacterMember? member, IconData? icon}) => CharacterTile(
      groupId: agent.id,
      member: member,
      icon: icon,
      size: _MemberOption.faceSize,
      radius: _MemberOption.faceSize / 2,
      initialsStyle: initials,
    );
    return [
      (
        value: null,
        label: loc.t('library.members.everything'),
        face: Container(
          decoration: BoxDecoration(color: palette.track, shape: BoxShape.circle),
          child: Icon(Icons.grid_view_rounded, size: 12, color: palette.text2),
        ),
      ),
      (
        value: const MarketplaceMember(null, ''),
        label: wholeAgentLabel(loc, agent.members.length),
        face: tile(icon: Icons.group_rounded),
      ),
      for (final m in agent.members)
        if (categories[m.id] case final category?)
          (value: MarketplaceMember(category, m.name), label: m.name, face: tile(member: m)),
    ];
  }

  /// ← and → move the hot option round [options], which starts on [picked]; Enter or Space picks it. Reads [_hot]
  /// rather than a build's copy, since several keys can land before the next build.
  KeyEventResult _onKey(KeyEvent event, List<_StepOption> options, int picked) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final hot = (_hot ?? picked).clamp(0, options.length - 1);
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowLeft) {
      final step = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      setState(() => _hot = (hot + step) % options.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) widget.onPick(options[hot].value);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final palette = ZenithPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final options = _options(loc);
    final picked = math.max(0, options.indexWhere((o) => o.value == widget.member));
    final hot = (_hot ?? picked).clamp(0, options.length - 1);
    final title = loc.t('marketplace.picker_members_title', params: {'name': widget.character.name});

    final hint = _hintRow(
      loc.t('marketplace.picker_members_hint'),
      {
        'arrows': const Row(mainAxisSize: MainAxisSize.min, spacing: _hintGap, children: [Keycap('←'), Keycap('→')]),
        // The board sets the Enter key a step further from the word before it.
        'enter': const Padding(padding: EdgeInsets.only(left: 4), child: Keycap('Enter')),
      },
      textTheme.labelSmall!.copyWith(color: palette.text3, fontWeight: FontWeight.w400, letterSpacing: 0),
    );

    return Focus(
      focusNode: _focus,
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: (_, event) => _onKey(event, options, picked),
      child: Semantics(
        container: true,
        role: ui.SemanticsRole.radioGroup,
        label: title,
        child: Container(
          margin: const EdgeInsets.fromLTRB(14, 2, 14, 10),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          decoration: BoxDecoration(
            color: palette.inset,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _focused ? palette.accent : Color.lerp(palette.insetLine, palette.accent, 0.3)!),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              SizedBox(
                height: 20,
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium!.copyWith(color: palette.text3),
                      ),
                    ),
                    if (_focused) hint,
                  ],
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < options.length; i++)
                    _MemberOption(
                      label: options[i].label,
                      face: options[i].face,
                      selected: i == picked,
                      hot: _focused && i == hot,
                      onPressed: () => widget.onPick(options[i].value),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One option of [MembersStep]: a 32px pill with a round face and a name, in the chip's picked look when it is the
/// pick, and ringed in the accent while the keyboard is on it.
class _MemberOption extends StatefulWidget {
  const _MemberOption({
    required this.label,
    required this.face,
    required this.selected,
    required this.hot,
    required this.onPressed,
  });

  static const double faceSize = 22;

  final String label;
  final Widget face;
  final bool selected;
  final bool hot;
  final VoidCallback onPressed;

  @override
  State<_MemberOption> createState() => _MemberOptionState();
}

class _MemberOptionState extends State<_MemberOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = ZenithPalette.of(context);
    final text = Theme.of(context).textTheme;
    final selected = widget.selected;
    const pill = BorderRadius.all(Radius.circular(999));
    final pillBox = Container(
      height: 32,
      padding: const EdgeInsets.fromLTRB(5, 0, 12, 0),
      decoration: BoxDecoration(
        color: selected ? palette.selected.background : palette.chip,
        borderRadius: pill,
        border: Border.all(
          color: selected ? palette.selected.border! : (_hovered ? palette.edge : palette.line),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 7,
        children: [
          ClipOval(child: SizedBox.square(dimension: _MemberOption.faceSize, child: widget.face)),
          Text(
            widget.label,
            maxLines: 1,
            style: text.labelMedium!.copyWith(
              color: selected ? palette.selected.foreground : (_hovered ? palette.text : palette.textProse),
            ),
          ),
        ],
      ),
    );

    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      selected: selected,
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          // The ring 2px outside the pill, as an outline with an offset.
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              pillBox,
              if (widget.hot)
                Positioned(
                  left: -4,
                  top: -4,
                  right: -4,
                  bottom: -4,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: pill,
                        border: Border.all(color: palette.accent, width: 2),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
