import 'dart:async';
import 'dart:developer';

import 'package:daufootytipping/models/daucomp.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_gamelist.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_geometry.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:flutter/material.dart';
import 'package:daufootytipping/pages/user_home/user_home_tips_card_adapter.dart';
import 'package:daufootytipping/widgets/tips/tips_card_layout.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:watch_it/watch_it.dart';
import 'package:daufootytipping/constants/paths.dart' as p;
import 'package:daufootytipping/widgets/empty_state_card.dart';

class StatPercentTipped extends StatefulWidget {
  const StatPercentTipped({super.key});

  @override
  StatPercentTippedState createState() => StatPercentTippedState();
}

class StatPercentTippedState extends State<StatPercentTipped> {
  /// How much of the list's height, from the top, the fade under the title
  /// takes.
  static const double _topFadeFraction = 0.06;

  TipsCardLayout? _cardLayout;
  String? _cardLayoutKey;
  DAUCompsViewModel daucompsViewModel = di<DAUCompsViewModel>();

  String? _lastScrolledCompDbKey;
  bool _selectingActiveComp = false;
  late ScrollController scrollController;
  late FocusNode focusNode;

  @override
  void initState() {
    log('StatPercentTipped.constructor()');
    super.initState();

    focusNode = FocusNode();
    scrollController = ScrollController();
    daucompsViewModel.addListener(_handleDAUCompsUpdated);
    _ensureSelectedComp();
  }

  void _handleDAUCompsUpdated() {
    if (!mounted) return;
    _ensureSelectedComp();
  }

  /// Opens each comp on its latest completed round, once the list it scrolls
  /// has been laid out.
  void _scrollToLatestCompletedRound(
    DAUComp selectedComp,
    List<TipsLeagueSection> sections,
  ) {
    if (_lastScrolledCompDbKey == selectedComp.dbkey || sections.isEmpty) {
      return;
    }
    _lastScrolledCompDbKey = selectedComp.dbkey;
    final targetOffset = latestCompletedRoundOffset(
      selectedComp: selectedComp,
      sections: sections,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) {
        return;
      }
      scrollController.jumpTo(
        targetOffset.clamp(0.0, scrollController.position.maxScrollExtent),
      );
    });
  }

  void _ensureSelectedComp() {
    if (_selectingActiveComp ||
        daucompsViewModel.selectedDAUComp != null ||
        daucompsViewModel.activeDAUComp == null) {
      return;
    }

    _selectingActiveComp = true;
    unawaited(
      daucompsViewModel
          .changeDisplayedDAUComp(daucompsViewModel.activeDAUComp!, false)
          .whenComplete(() {
            _selectingActiveComp = false;
          }),
    );
  }

  void _handleKeyEvent(KeyEvent event, BuildContext context) {
    if (event is KeyDownEvent) {
      final double viewportHeight = MediaQuery.sizeOf(context).height;

      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        _scrollBy(100);
      } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        _scrollBy(-100);
      } else if (event.logicalKey == LogicalKeyboardKey.space) {
        _scrollBy(300);
      } else if (event.logicalKey == LogicalKeyboardKey.pageDown) {
        _scrollBy(viewportHeight);
      } else if (event.logicalKey == LogicalKeyboardKey.pageUp) {
        _scrollBy(-viewportHeight);
      }
    }
  }

  void _scrollBy(double offset) {
    scrollController.animateTo(
      scrollController.offset + offset,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    log('StatPercentTipped.build()');
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;

    if (daucompsViewModel.selectedDAUComp == null) {
      return Center(
        child: SizedBox(
          height: 75,
          child: Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kCardCornerRadius),
            ),
            color: Colors.black38,
            child: Center(
              child: Text(
                'Nothing to see here.\nContact support: ${p.supportUrl}.',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        _syncCardLayout(context, constraints.maxWidth);
        final cardLayout = _cardLayout;
        if (cardLayout == null) {
          return const SizedBox.shrink();
        }
        return KeyboardListener(
          focusNode: focusNode,
          autofocus: true,
          onKeyEvent: (event) => _handleKeyEvent(event, context),
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<DAUCompsViewModel>.value(
                value: daucompsViewModel,
              ),
            ],
            child: Consumer<DAUCompsViewModel>(
              builder: (context, daucompsViewmodelConsumer, client) {
                final selectedComp = daucompsViewmodelConsumer.selectedDAUComp;
                if (selectedComp == null) {
                  return const SizedBox.shrink();
                }
                final sections = buildTipsLeagueSections(
                  selectedComp: selectedComp,
                  cardExtent: cardLayout.cardExtent,
                  headerExtent: cardLayout.headerExtent,
                  officialFixtureScoresOnly: true,
                );
                _scrollToLatestCompletedRound(selectedComp, sections);

                return ChangeNotifierProvider<StatsViewModel?>.value(
                  value: daucompsViewmodelConsumer.statsViewModel,
                  child: Scaffold(
                    // The backdrop the page is pushed over shows through,
                    // as on the other tips pages, and the list scrolls
                    // under the floating controls rather than stopping
                    // short of them.
                    backgroundColor: Colors.transparent,
                    body: AppUnderControlsArea(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              16.0,
                              8.0,
                              16.0,
                              0.0,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Hero(
                                      tag: 'percentage',
                                      child: Icon(
                                        Icons.percent,
                                        size: 50,
                                        color: appPanelTextColor(context),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'Percentage Tipped',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                              color: appPanelTextColor(context),
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(top: 8.0),
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        const TextSpan(
                                          text: 'Breakdown of how people tipped each game. Legend: ',
                                        ),
                                        WidgetSpan(
                                          alignment:
                                              PlaceholderAlignment.middle,
                                          child: Container(
                                            width: 18,
                                            height: 14,
                                            decoration: BoxDecoration(
                                              color: selectedTipColor(dark),
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    kCardCornerRadius,
                                                  ),
                                            ),
                                          ),
                                        ),
                                        const TextSpan(text: ' = Your tip, '),
                                        WidgetSpan(
                                          alignment:
                                              PlaceholderAlignment.middle,
                                          child: Icon(
                                            gameResultIcon,
                                            size: 18,
                                            color: gameResultIconColor(dark),
                                          ),
                                        ),
                                        const TextSpan(text: ' = Game result.'),
                                      ],
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color:
                                              appPanelTextColor(context) ??
                                              Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (sections.isEmpty)
                            const EmptyStateCard(
                              title: 'Tipping breakdown coming soon',
                              message: "Each game's breakdown will appear once its final score is in.",
                            )
                          else
                            Expanded(
                              // The cards dissolve into the title as they
                              // scroll up to it, instead of being cut off by
                              // a hard edge under the text.
                              child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (bounds) =>
                                    const LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black,
                                      ],
                                      stops: [0, _topFadeFraction],
                                    ).createShader(bounds),
                                child: CustomScrollView(
                                  controller: scrollController,
                                  restorationId: 'statsPercentTippedView',
                                  slivers: [
                                    for (
                                      var sectionIndex = 0;
                                      sectionIndex < sections.length;
                                      sectionIndex++
                                    )
                                      buildRoundLeagueSection(
                                        section: sections[sectionIndex],
                                        dauCompsViewModel:
                                            daucompsViewmodelConsumer,
                                        currentTipper: di<TippersViewModel>()
                                            .selectedTipper,
                                        isPercentStatsPage: true,
                                        layout: cardLayout,
                                      ),
                                    SliverToBoxAdapter(
                                      child: SizedBox(
                                        height: AppScrollEndPadding.of(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// Percentage cards carry a single panel, so they measure on their own terms.
  /// Width comes from the list's constraints, never from MediaQuery.
  void _syncCardLayout(BuildContext context, double width) {
    final selectedComp = daucompsViewModel.selectedDAUComp;
    if (selectedComp == null || width <= 0) {
      return;
    }
    final textScaler = MediaQuery.textScalerOf(context);
    final textTheme = Theme.of(context).textTheme;
    final key = '${selectedComp.dbkey}:$width:${textScaler.scale(16)}';
    if (key == _cardLayoutKey && _cardLayout != null) {
      return;
    }
    _cardLayoutKey = key;
    _cardLayout = TipsCardLayout.measure(
      width: width,
      textScaler: textScaler,
      textTheme: textTheme,
      textDirection: Directionality.of(context),
      cards: [
        for (final card in tipsMeasurementCards(selectedComp.daurounds))
          card.content(textTheme),
      ],
      percentStats: true,
    );
  }

  @override
  void dispose() {
    daucompsViewModel.removeListener(_handleDAUCompsUpdated);
    focusNode.dispose();
    scrollController.dispose();
    super.dispose();
  }
}
