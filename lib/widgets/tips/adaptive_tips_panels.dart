import 'package:daufootytipping/models/league.dart';
import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/team_logo.dart';
import 'package:flutter/material.dart';

import 'adaptive_tips_card.dart';
import 'tips_card_layout.dart';
import 'tips_choice_panel.dart';
import 'tips_team_name.dart';

/// The card's two teams, which open the comparison when tapped, or the live
/// score editor while the game is being played.
class TipsMatchup extends StatelessWidget {
  /// The matchup of [data], laid out as [layout] says.
  const TipsMatchup({
    super.key,
    required this.data,
    required this.layout,
    required this.onMatchup,
  });

  /// The card shown.
  final TipsCardDisplay data;

  /// How the card is laid out.
  final TipsCardLayout layout;

  /// Opens the comparison or the score editor, if anything.
  final VoidCallback? onMatchup;

  @override
  Widget build(BuildContext context) {
    final editable =
        data.status == TipsStatus.live || data.status == TipsStatus.interim;
    final logoSize = TipsCardLayout.teamLogoSize(
      MediaQuery.textScalerOf(context),
      Theme.of(context).textTheme,
    );
    Widget logo(TipsTeamDisplay team) =>
        _TeamLogoHero(team: team, size: logoSize);
    TextSpan name(TipsTeamDisplay team, {bool rankAfterName = false}) =>
        team.text(
          appPanelTextTheme(context),
          rankAfterName: rankAfterName,
          highlight: appSelectionColor(context),
          onHighlight: appOnSelectionColor(context),
        );
    final middle = _MatchupMiddle(
      editable: editable,
      home: logo(data.home),
      away: logo(data.away),
    );
    final Widget teams = switch (layout.mode) {
      TipsCardMode.wide => _WideNames(
        home: name(data.home),
        away: name(
          data.away,
          rankAfterName:
              data.status == TipsStatus.upcoming ||
              data.status == TipsStatus.today,
        ),
        middle: middle,
      ),
      TipsCardMode.stacked || TipsCardMode.compact => TipsStackedTeams(
        home: data.home,
        away: data.away,
        editable: editable,
        logo: logo,
      ),
      TipsCardMode.standard => TipsNamesColumn(
        home: TipsNameLine.padded(name(data.home)),
        away: TipsNameLine.padded(name(data.away)),
        between: middle,
      ),
    };
    return Semantics(
      button: onMatchup != null,
      label: editable ? 'Edit live score' : 'Compare teams',
      child: InkWell(
        onTap: onMatchup,
        // The "V" and the edit pencil take the panel's text colour too.
        child: DefaultTextStyle.merge(
          style: TextStyle(color: appPanelTextColor(context)),
          child: IconTheme.merge(
            data: IconThemeData(color: appPanelTextColor(context)),
            child: Center(child: teams),
          ),
        ),
      ),
    );
  }
}

/// Between the names: the edit pencil while the score can be edited, or the
/// two logos either side of a "V".
class _MatchupMiddle extends StatelessWidget {
  const _MatchupMiddle({
    required this.editable,
    required this.home,
    required this.away,
  });

  final bool editable;
  final Widget home;
  final Widget away;

  @override
  Widget build(BuildContext context) {
    if (editable) {
      return Icon(
        Icons.edit,
        size: TipsCardLayout.scaledIconSize(
          MediaQuery.textScalerOf(context),
          Theme.of(context).textTheme,
        ),
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [home, const Text(' V '), away],
    );
  }
}

/// A team's logo, flying to the ladder when the team has a hero tag.
class _TeamLogoHero extends StatelessWidget {
  const _TeamLogoHero({required this.team, required this.size});

  final TipsTeamDisplay team;
  final double size;

  @override
  Widget build(BuildContext context) {
    final picture = TeamLogo(
      teamDbKey: team.teamDbKey,
      teamName: team.name,
      size: size,
    );
    final tag = team.heroTag;
    return tag == null ? picture : Hero(tag: tag, child: picture);
  }
}

/// The two names either side of [middle], on one line.
class _WideNames extends StatelessWidget {
  const _WideNames({
    required this.home,
    required this.away,
    required this.middle,
  });

  final TextSpan home;
  final TextSpan away;
  final Widget middle;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Flexible(child: TipsNameLine.padded(home).child),
      middle,
      Flexible(child: TipsNameLine.padded(away).child),
    ],
  );
}

/// The five choices: chips to tip with, or, for [percentages], the share of
/// tippers who chose each, with the result marked.
class TipsChoices extends StatelessWidget {
  /// The choices on [data].
  const TipsChoices({
    super.key,
    required this.data,
    required this.layout,
    required this.percentages,
    required this.onTip,
  });

  /// The card shown.
  final TipsCardDisplay data;

  /// How the card is laid out.
  final TipsCardLayout layout;

  /// Whether the choices show percentages rather than taking tips.
  final bool percentages;

  /// Tips a choice, if the tipper can.
  final ValueChanged<GameResult>? onTip;

  @override
  Widget build(BuildContext context) {
    const options = TipsCardDisplay.options;
    final double? labelWidth = percentages
        ? _percentageWidth(context, data)
        : null;
    final onTip = this.onTip;
    return Stack(
      children: [
        TipsChoicePanel(
          arrangement: layout.choices,
          children: [
            for (final option in options)
              _TipsChoiceChip(
                data: data,
                layout: layout,
                option: option,
                percentageIndex: percentages ? options.indexOf(option) : null,
                labelWidth: labelWidth,
                onSelected: percentages
                    // Read-only, but a disabled chip is faded by its own
                    // painting, which dimmed the figures. They are enabled
                    // instead, and kept inert by the wrapper.
                    ? (_) {}
                    : data.saving || !data.canTip || onTip == null
                    ? null
                    : (_) => onTip(option),
              ),
          ],
        ),
        if (data.saving)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.3),
              child: const Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The width of a percentage chip's label: the widest of "100.0%" and the
/// longest choice names.
double _percentageWidth(BuildContext context, TipsCardDisplay data) {
  final painter = TextPainter(
    text: TextSpan(
      text: '100.0%',
      style: Theme.of(context).textTheme.labelLarge,
    ),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
  )..layout();
  var width = painter.width;
  for (final option in [GameResult.a, GameResult.e]) {
    painter.text = TextSpan(
      text: data.label(option),
      style: Theme.of(context).textTheme.labelSmall,
    );
    painter.layout();
    if (painter.width > width) width = painter.width;
  }
  painter.dispose();
  return width;
}

/// One choice as a chip.
///
/// In dark mode the chips are solid and light-on-dark, not the bright
/// light-theme chips the forced theme would hand them, which glared against the
/// dark panel they sit in.
class _TipsChoiceChip extends StatelessWidget {
  const _TipsChoiceChip({
    required this.data,
    required this.layout,
    required this.option,
    required this.percentageIndex,
    required this.labelWidth,
    required this.onSelected,
  });

  final TipsCardDisplay data;
  final TipsCardLayout layout;
  final GameResult option;

  /// The option's place among the percentages, or null for a chip to tip
  /// with.
  final int? percentageIndex;

  /// The width of a percentage label.
  final double? labelWidth;
  final ValueChanged<bool>? onSelected;

  @override
  Widget build(BuildContext context) {
    final trophySize = TipsCardLayout.scaledIconSize(
      MediaQuery.textScalerOf(context),
      Theme.of(context).textTheme,
      size: 18,
    );
    final bool dark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final Color? chipText = appPanelTextColor(context);
    final int? percentageIndex = this.percentageIndex;
    final Widget chip = ChoiceChip.elevated(
      label: percentageIndex == null
          ? Text(data.label(option), textAlign: TextAlign.center)
          : SizedBox(
              width: labelWidth,
              child: _PercentageLabel(
                data: data,
                option: option,
                index: percentageIndex,
              ),
            ),
      avatar: percentageIndex != null && data.result == option
          ? Icon(
              gameResultIcon,
              color: gameResultIconColor(dark),
              size: trophySize,
            )
          : null,
      avatarBoxConstraints: BoxConstraints.tightFor(
        width: trophySize,
        height: trophySize,
      ),
      tooltip: data.league == League.afl
          ? option.aflTooltip
          : option.nrlTooltip,
      showCheckmark: false,
      materialTapTargetSize: layout.mode == TipsCardMode.standard
          ? MaterialTapTargetSize.shrinkWrap
          : MaterialTapTargetSize.padded,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardCornerRadius),
      ),
      padding: EdgeInsets.zero,
      // The chip draws its colour over an opaque canvas of its own, so a
      // see-through colour only washes out to white: the dark chips are solid,
      // a step up from the panel they sit in.
      color: dark
          ? WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? selectedTipColor(dark)
                  : kChipDarkColor,
            )
          : null,
      surfaceTintColor: dark ? Colors.transparent : null,
      selectedColor: dark ? null : selectedTipColor(dark),
      labelStyle: chipText == null ? null : TextStyle(color: chipText),
      selected: data.selected == option,
      onSelected: onSelected,
    );
    return percentageIndex == null
        ? chip
        : ExcludeFocus(child: IgnorePointer(child: chip));
  }
}

/// A percentage chip's figure over the choice's name.
class _PercentageLabel extends StatelessWidget {
  const _PercentageLabel({
    required this.data,
    required this.option,
    required this.index,
  });

  final TipsCardDisplay data;
  final GameResult option;
  final int index;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bool dark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final percentages = data.percentages;
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        if (data.loading)
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          Text(
            // Unknown, not empty: the live tab has always marked a missing
            // percentage.
            percentages == null
                ? '?'
                : '${percentages[index].toStringAsFixed(1)}%',
            style: theme.textTheme.labelLarge?.copyWith(
              color: appPanelTextColor(context) ?? theme.colorScheme.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
        Text(
          data.label(option),
          style: theme.textTheme.labelSmall?.copyWith(
            color: dark ? Colors.white70 : theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
