import 'dart:async';
import 'dart:math' as math;

import 'package:daufootytipping/models/scoring.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/tips/adaptive_tips_card.dart';
import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';

import 'adaptive_tips_samples.dart';

/// Temporary entry point: flutter run -d web-server -t test/support/adaptive_tips_prototype.dart
/// The normal application entry point does not import this harness.
void main() => runApp(const AdaptiveTipsPrototypeApp());

const _roundJumps = <(String, int)>[
  ('Round 24', 0),
  ('Round 25', 4),
  ('Round 27', 8),
  ('First tippable', 10),
];

class AdaptiveTipsPrototypeApp extends StatelessWidget {
  const AdaptiveTipsPrototypeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Adaptive Tips prototype',
    debugShowCheckedModeBanner: false,
    theme: FlexThemeData.light(
      scheme: FlexScheme.green,
      fontFamily: appFontFamily,
    ),
    home: const AdaptiveTipsPrototype(),
  );
}

class AdaptiveTipsPrototype extends StatefulWidget {
  const AdaptiveTipsPrototype({super.key});

  @override
  State<AdaptiveTipsPrototype> createState() => _AdaptiveTipsPrototypeState();
}

class _AdaptiveTipsPrototypeState extends State<AdaptiveTipsPrototype> {
  var _viewport = const _ViewportState();
  var _options = const _SampleOptions();
  final _scroll = ScrollController();
  final _selected = <String, GameResult>{};
  final _saving = <String>{};
  final _panels = <String, TipsPanel>{};
  final _timers = <Timer>[];
  TipsCardLayout? _previousLayout;
  double _previousHeader = 0;
  int _geometryRevision = 0;

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _scroll.dispose();
    super.dispose();
  }

  double _gameTop(int index, double extent, double header) =>
      (index ~/ 4) * (4 * extent + header) + header + (index % 4) * extent;

  void _restoreGeometry(TipsCardLayout next, double header, int count) {
    final previous = _previousLayout;
    if (previous != null &&
        _scroll.hasClients &&
        (previous.cardExtent != next.cardExtent || _previousHeader != header)) {
      final visibleTop = _scroll.offset + _previousHeader;
      var index = 0;
      while (index < count - 1 &&
          _gameTop(index, previous.cardExtent, _previousHeader) +
                  previous.cardExtent <=
              visibleTop) {
        index++;
      }
      final relative =
          _gameTop(index, previous.cardExtent, _previousHeader) - visibleTop;
      final target =
          _gameTop(index, next.cardExtent, header) - header - relative;
      final revision = ++_geometryRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients || revision != _geometryRevision) {
          return;
        }
        _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
      });
    }
    _previousLayout = next;
    _previousHeader = header;
  }

  void _jumpToGame(int index) {
    final layout = _previousLayout;
    if (layout == null || !_scroll.hasClients) return;
    _scroll.jumpTo(
      (_gameTop(index, layout.cardExtent, _previousHeader) - _previousHeader)
          .clamp(0.0, _scroll.position.maxScrollExtent),
    );
  }

  void _tip(String id, GameResult result) {
    setState(() {
      _selected[id] = result;
      _saving.add(id);
    });
    _timers.add(
      Timer(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _saving.remove(id));
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cards = tipsSamples(
      selections: _selected,
      saving: _saving,
      loading: _options.loading,
      longNames: _options.longNames,
      kickoff: _options.kickoff,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Adaptive Tips · sample data')),
      body: Column(
        children: [
          _PrototypeControls(
            viewport: _viewport,
            options: _options,
            onViewportUpdate: (update) =>
                setState(() => _viewport = update(_viewport)),
            onOptionsUpdate: (update) =>
                setState(() => _options = update(_options)),
            onJumpToGame: _jumpToGame,
          ),
          Expanded(
            child: _PrototypeViewport(
              viewport: _viewport,
              cards: cards,
              percentStats: _options.percent,
              listContext: _SampleListContext(
                scrollController: _scroll,
                panels: _panels,
                onMeasure: _restoreGeometry,
                onTip: _tip,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewportState {
  const _ViewportState({this.width = 390, this.height = 740, this.scale = 1});

  final double width;
  final double height;
  final double scale;

  _ViewportState copyWith({double? width, double? height, double? scale}) =>
      _ViewportState(
        width: width ?? this.width,
        height: height ?? this.height,
        scale: scale ?? this.scale,
      );

  _ViewportState rotated() => width < 700
      ? copyWith(width: 844, height: 390)
      : copyWith(width: 390, height: 740);
}

class _SampleOptions {
  const _SampleOptions({
    this.percent = false,
    this.loading = false,
    this.longNames = false,
    this.kickoff = false,
  });

  final bool percent;
  final bool loading;
  final bool longNames;
  final bool kickoff;

  _SampleOptions copyWith({
    bool? percent,
    bool? loading,
    bool? longNames,
    bool? kickoff,
  }) => _SampleOptions(
    percent: percent ?? this.percent,
    loading: loading ?? this.loading,
    longNames: longNames ?? this.longNames,
    kickoff: kickoff ?? this.kickoff,
  );
}

class _SampleListContext {
  const _SampleListContext({
    required this.scrollController,
    required this.panels,
    required this.onMeasure,
    required this.onTip,
  });

  final ScrollController scrollController;
  final Map<String, TipsPanel> panels;
  final void Function(TipsCardLayout layout, double headerHeight, int count)
  onMeasure;
  final void Function(String id, GameResult result) onTip;
}

class _WidthSlider extends StatelessWidget {
  const _WidthSlider({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 230,
    child: Row(
      children: [
        Text('Width ${value.round()}'),
        Expanded(
          child: Slider(
            key: const Key('width'),
            min: 240,
            max: 1600,
            value: value,
            onChanged: onChanged,
          ),
        ),
      ],
    ),
  );
}

class _TextScaleSlider extends StatelessWidget {
  const _TextScaleSlider({required this.value, required this.onChanged});

  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 210,
    child: Row(
      children: [
        Text('Text ${value.toStringAsFixed(1)}×'),
        Expanded(
          child: Slider(
            key: const Key('text-scale'),
            min: 1,
            max: 3.2,
            divisions: 22,
            value: value,
            onChanged: onChanged,
          ),
        ),
      ],
    ),
  );
}

class _PrototypeControls extends StatelessWidget {
  const _PrototypeControls({
    required this.viewport,
    required this.options,
    required this.onViewportUpdate,
    required this.onOptionsUpdate,
    required this.onJumpToGame,
  });

  final _ViewportState viewport;
  final _SampleOptions options;
  final ValueChanged<_ViewportState Function(_ViewportState)> onViewportUpdate;
  final ValueChanged<_SampleOptions Function(_SampleOptions)> onOptionsUpdate;
  final ValueChanged<int> onJumpToGame;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Wrap(
      spacing: 12,
      runSpacing: 0,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _WidthSlider(
          value: viewport.width,
          onChanged: (v) =>
              onViewportUpdate((current) => current.copyWith(width: v)),
        ),
        _TextScaleSlider(
          value: viewport.scale,
          onChanged: (v) =>
              onViewportUpdate((current) => current.copyWith(scale: v)),
        ),
        TextButton.icon(
          key: const Key('rotate'),
          icon: const Icon(Icons.screen_rotation),
          label: const Text('Rotate'),
          onPressed: () => onViewportUpdate((current) => current.rotated()),
        ),
        FilterChip(
          label: const Text('Percentage tipped'),
          selected: options.percent,
          onSelected: (value) =>
              onOptionsUpdate((current) => current.copyWith(percent: value)),
        ),
        FilterChip(
          label: const Text('Loading'),
          selected: options.loading,
          onSelected: (value) =>
              onOptionsUpdate((current) => current.copyWith(loading: value)),
        ),
        FilterChip(
          label: const Text('Long names'),
          selected: options.longNames,
          onSelected: (value) =>
              onOptionsUpdate((current) => current.copyWith(longNames: value)),
        ),
        FilterChip(
          label: const Text('Simulate kickoff'),
          selected: options.kickoff,
          onSelected: (value) =>
              onOptionsUpdate((current) => current.copyWith(kickoff: value)),
        ),
        for (final (label, index) in _roundJumps)
          TextButton(onPressed: () => onJumpToGame(index), child: Text(label)),
      ],
    ),
  );
}

class _PrototypeViewport extends StatelessWidget {
  const _PrototypeViewport({
    required this.viewport,
    required this.cards,
    required this.percentStats,
    required this.listContext,
  });

  final _ViewportState viewport;
  final List<TipsCardDisplay> cards;
  final bool percentStats;
  final _SampleListContext listContext;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = math.min(viewport.width, bounds.maxWidth);
      return Center(
        child: SizedBox(
          width: width,
          height: math.min(viewport.height, bounds.maxHeight),
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(viewport.scale)),
            child: _MeasuredSampleArea(
              width: width,
              scale: viewport.scale,
              cards: cards,
              percentStats: percentStats,
              listContext: listContext,
            ),
          ),
        ),
      );
    },
  );
}

class _MeasuredSampleArea extends StatelessWidget {
  const _MeasuredSampleArea({
    required this.width,
    required this.scale,
    required this.cards,
    required this.percentStats,
    required this.listContext,
  });

  final double width;
  final double scale;
  final List<TipsCardDisplay> cards;
  final bool percentStats;
  final _SampleListContext listContext;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final layout = TipsCardLayout.measure(
      width: width,
      textScaler: MediaQuery.textScalerOf(context),
      textTheme: textTheme,
      textDirection: Directionality.of(context),
      cards: [for (final card in cards) card.content(textTheme)],
      percentStats: percentStats,
    );
    final headerHeight = 80.0 * scale;
    listContext.onMeasure(layout, headerHeight, cards.length);
    return Column(
      children: [
        _DiagnosticsBanner(layout: layout, width: width),
        Expanded(
          child: _SampleGamesList(
            cards: cards,
            layout: layout,
            headerHeight: headerHeight,
            percentStats: percentStats,
            listContext: listContext,
          ),
        ),
      ],
    );
  }
}

class _DiagnosticsBanner extends StatelessWidget {
  const _DiagnosticsBanner({required this.layout, required this.width});

  final TipsCardLayout layout;
  final double width;

  @override
  Widget build(BuildContext context) => MediaQuery.withNoTextScaling(
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Text(
        '${layout.mode.name} · ${layout.choices.name} · '
        '${width.round()} px · card ${layout.cardExtent.ceil()} px\n'
        'Measured minimums: standard ${layout.standardMinWidth.ceil()}, '
        'wide ${layout.wideMinWidth.ceil()}',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 12),
      ),
    ),
  );
}

class _SampleGamesList extends StatelessWidget {
  const _SampleGamesList({
    required this.cards,
    required this.layout,
    required this.headerHeight,
    required this.percentStats,
    required this.listContext,
  });

  final List<TipsCardDisplay> cards;
  final TipsCardLayout layout;
  final double headerHeight;
  final bool percentStats;
  final _SampleListContext listContext;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    key: const Key('sample-list-visual'),
    child: ColoredBox(
      color: const Color(0xffd9e5d7),
      child: CustomScrollView(
        key: const Key('sample-list'),
        controller: listContext.scrollController,
        slivers: [
          for (var round = 0; round < 3; round++)
            SliverMainAxisGroup(
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _SampleHeader(
                    height: headerHeight,
                    round: [24, 25, 27][round],
                    league: round == 0 ? 'AFL' : 'NRL',
                  ),
                ),
                SliverFixedExtentList(
                  itemExtent: layout.cardExtent,
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _SampleCardTile(
                      card: cards[round * 4 + index],
                      layout: layout,
                      percentStats: percentStats,
                      listContext: listContext,
                    ),
                    childCount: 4,
                  ),
                ),
              ],
            ),
        ],
      ),
    ),
  );
}

class _SampleCardTile extends StatelessWidget {
  const _SampleCardTile({
    required this.card,
    required this.layout,
    required this.percentStats,
    required this.listContext,
  });

  final TipsCardDisplay card;
  final TipsCardLayout layout;
  final bool percentStats;
  final _SampleListContext listContext;

  @override
  Widget build(BuildContext context) => AdaptiveTipsCard(
    key: ValueKey(card.id),
    data: card,
    layout: layout,
    percentStats: percentStats,
    activePanel:
        listContext.panels[card.id] ??
        (card.hasResult ? TipsPanel.result : TipsPanel.tips),
    onPanelChanged: (panel) => listContext.panels[card.id] = panel,
    onTip: (result) => listContext.onTip(card.id, result),
    onMatchup: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${card.home.name} v ${card.away.name}'),
        content: const Text(
          'Sample interaction only. Live score editing and team comparison remain owned by the live application.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  );
}

class _SampleHeader extends SliverPersistentHeaderDelegate {
  _SampleHeader({
    required this.height,
    required this.round,
    required this.league,
  });

  final double height;
  final int round;
  final String league;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  bool shouldRebuild(covariant _SampleHeader oldDelegate) =>
      height != oldDelegate.height ||
      round != oldDelegate.round ||
      league != oldDelegate.league;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => SizedBox.expand(
    child: Card(
      color: const Color(0xff34453b),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: 'Round\n'),
                    TextSpan(
                      text: '$round',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(color: Colors.white),
                    ),
                  ],
                ),
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: Colors.white),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                'Points: 7 / 12\nMargins: 1 / 5\nRank: 7 ↑ 21',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: Colors.white),
              ),
            ),
            Expanded(
              child: Text(
                league,
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(color: Colors.lightGreenAccent),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
