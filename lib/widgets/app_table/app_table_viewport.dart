import 'dart:math' as math;

import 'package:daufootytipping/theme_data.dart';
import 'package:flutter/material.dart';

import 'app_table_layout.dart';

/// Where an AppTable's parts go in the box it is given: the heading's height,
/// the scrollbar lanes, and the gap either side of a table narrower than the
/// pane.
class AppTableGeometry {
  const AppTableGeometry._({
    required this.lane,
    required this.horizontalLane,
    required this.availableHeight,
    required this.contentHeight,
    required this.headerViewport,
    required this.sideGap,
    required this.endPadding,
    required this.rowsHeight,
  });

  /// The geometry of [rowCount] rows laid out as [layout] in [bounds].
  ///
  /// A table that [fitToRows] is as tall as its rows and has no lane beside
  /// them; one that fills its height keeps [endPadding] below its last row,
  /// clear of the floating controls.
  factory AppTableGeometry.resolve({
    required AppTableLayout layout,
    required BoxConstraints bounds,
    required int rowCount,
    required bool fitToRows,
    required double endPadding,
  }) {
    final double horizontalLane = layout.scrollsHorizontally
        ? AppTableLayout.scrollbarLane
        : 0.0;
    final double rowsHeight = rowCount * layout.rowHeight;
    final double availableHeight = fitToRows
        ? layout.headerHeight + rowsHeight + horizontalLane
        : bounds.maxHeight;
    final double contentHeight = math.max(
      0.0,
      availableHeight - horizontalLane,
    );
    return AppTableGeometry._(
      lane: fitToRows ? 0.0 : AppTableLayout.scrollbarLane,
      horizontalLane: horizontalLane,
      availableHeight: availableHeight,
      contentHeight: contentHeight,
      headerViewport: math.min(
        layout.headerHeight,
        math.max(
          0.0,
          contentHeight - math.min(layout.rowHeight, contentHeight / 2),
        ),
      ),
      // The scrollbar tracks occupy explicit lanes outside the content
      // viewport.
      sideGap: math.max(0.0, (layout.viewportWidth - layout.contentWidth) / 2),
      endPadding: fitToRows ? 0.0 : endPadding,
      rowsHeight: rowsHeight,
    );
  }

  /// The width of the lane beside the rows for the vertical scrollbar.
  final double lane;

  /// The height of the lane below the rows for the horizontal scrollbar.
  final double horizontalLane;

  /// The table's whole height.
  final double availableHeight;

  /// The height above the horizontal scrollbar's lane.
  final double contentHeight;

  /// The heading's height: all of it, unless a short pane cuts it short to
  /// keep room for rows.
  final double headerViewport;

  /// The gap either side of a table narrower than its pane.
  final double sideGap;

  /// The room kept below the last row for the floating controls.
  final double endPadding;

  /// The height of all the rows together.
  final double rowsHeight;

  /// Whether the rows, and the room below them, are taller than their space.
  bool get overflowsVertically =>
      rowsHeight + endPadding > contentHeight - headerViewport;

  /// How far the rows end below the top of their space, scrolled by
  /// [verticalOffset].
  double rowsEnd(double verticalOffset) => rowsHeight - verticalOffset;
}

/// The heading, held still above the rows and slid against the horizontal
/// scroll. A short pane cuts it short, and it scrolls by itself to be read.
class AppTableHeadingStrip extends StatelessWidget {
  /// The strip showing [heading].
  const AppTableHeadingStrip({
    super.key,
    required this.geometry,
    required this.layout,
    required this.horizontal,
    required this.headingVertical,
    required this.heading,
  });

  /// Where the table's parts go.
  final AppTableGeometry geometry;

  /// The table's resolved layout.
  final AppTableLayout layout;

  /// The rows' horizontal scroll, which the heading follows.
  final ScrollController horizontal;

  /// The heading's own scroll, when it is cut short.
  final ScrollController headingVertical;

  /// The heading row.
  final Widget heading;

  @override
  Widget build(BuildContext context) {
    Widget header = heading;
    if (geometry.headerViewport < layout.headerHeight) {
      // Very short landscape panes retain room for rows. The heading stays
      // pinned and can be scrolled to read its full labels without shrinking
      // text. Its scrolling is not the page's.
      header = SizedBox(
        height: geometry.headerViewport,
        child: NotificationListener<ScrollNotification>(
          onNotification: (_) => true,
          child: SingleChildScrollView(
            controller: headingVertical,
            child: header,
          ),
        ),
      );
    }
    return SizedBox(
      height: geometry.headerViewport,
      // The heading's colour carries on over the scrollbar's lane, so the bar
      // starts under the heading rather than beside it, and the table's top
      // corners match on both sides.
      child: DecoratedBox(
        key: const Key('appTableHeaderBackground'),
        decoration: BoxDecoration(
          color: kTableHeaderColor,
          border: Border(
            bottom: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: ClipRect(
          child: Padding(
            padding: EdgeInsetsDirectional.only(end: geometry.lane),
            // The heading is as wide as the table, which may be wider than the
            // pane. Align would clamp it to the pane and leave its row
            // overflowing; the scroller it used to sit in gave it unbounded
            // width, and this does the same.
            child: OverflowBox(
              alignment: AlignmentDirectional.centerStart,
              maxWidth: double.infinity,
              child: AnimatedBuilder(
                animation: horizontal,
                builder: (context, child) => Transform.translate(
                  offset: Offset(
                    geometry.sideGap -
                        (horizontal.hasClients ? horizontal.offset : 0),
                    0,
                  ),
                  child: child,
                ),
                child: SizedBox(width: layout.contentWidth, child: header),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The rows, scrolling both ways, under the vertical scrollbar.
///
/// The heading is held outside the vertical scrollbar and slid against the
/// horizontal offset instead of being carried by the scroller. RawScrollbar
/// measures its track from the scrollable's viewport, not from its own box, so
/// a bar wrapping the heading as well subtracts that height twice: once
/// because the rows exclude it, and again from any padding meant to clear it.
/// The thumb then stopped a heading short of the last row.
class AppTableScrollers extends StatelessWidget {
  /// The scrolling [rows].
  const AppTableScrollers({
    super.key,
    required this.geometry,
    required this.layout,
    required this.horizontal,
    required this.vertical,
    required this.thumb,
    required this.rows,
  });

  /// Where the table's parts go.
  final AppTableGeometry geometry;

  /// The table's resolved layout.
  final AppTableLayout layout;

  /// The rows' horizontal scroll.
  final ScrollController horizontal;

  /// The rows' vertical scroll.
  final ScrollController vertical;

  /// The scrollbar's colour.
  final Color thumb;

  /// The rows, or what stands in for them.
  final Widget rows;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: geometry.horizontalLane),
      child: RawScrollbar(
        key: const Key('appTableVerticalScrollbar'),
        controller: vertical,
        thumbVisibility: geometry.overflowsVertically,
        thickness: AppTableLayout.scrollbarThickness,
        scrollbarOrientation: direction == TextDirection.ltr
            ? ScrollbarOrientation.right
            : ScrollbarOrientation.left,
        // Follows the table rather than the pane: a centred table leaves a bar
        // at the pane's edge floating away from the rows it describes. A
        // full-width table has no gap. The track stops where the last row does
        // at the end of the scroll, above the room kept for the controls.
        padding: EdgeInsetsDirectional.only(end: geometry.sideGap)
            .resolve(direction)
            .copyWith(bottom: geometry.endPadding),
        thumbColor: thumb,
        notificationPredicate: (notification) =>
            notification.metrics.axis == Axis.vertical,
        child: Padding(
          padding: EdgeInsetsDirectional.only(end: geometry.lane),
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(scrollbars: false),
            child: SingleChildScrollView(
              controller: horizontal,
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: layout.viewportWidth),
                child: Center(
                  child: SizedBox(width: layout.contentWidth, child: rows),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The track of the lane beside the rows, which ends with the last row rather
/// than with the room left below it for the floating controls.
class AppTableRowsLane extends StatelessWidget {
  /// The lane's track, in [colour].
  const AppTableRowsLane({
    super.key,
    required this.geometry,
    required this.vertical,
    required this.colour,
  });

  /// Where the table's parts go.
  final AppTableGeometry geometry;

  /// The rows' vertical scroll.
  final ScrollController vertical;

  /// The track's colour.
  final Color colour;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: vertical,
    builder: (context, child) {
      final offset = vertical.hasClients ? vertical.offset : 0.0;
      return Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: geometry.lane,
          height: math.max(0.0, geometry.rowsEnd(offset)),
          child: child,
        ),
      );
    },
    child: ColoredBox(color: colour),
  );
}

/// The horizontal scrollbar and its track, under [scrollers].
///
/// Where the last row ends, the bar follows it up, rather than sitting
/// orphaned at the foot of the pane under the room kept for the floating
/// controls.
class AppTableHorizontalBar extends StatelessWidget {
  /// The bar for [horizontal], over [scrollers].
  const AppTableHorizontalBar({
    super.key,
    required this.geometry,
    required this.vertical,
    required this.horizontal,
    required this.scrollsHorizontally,
    required this.trackColour,
    required this.thumb,
    required this.scrollers,
  });

  /// Where the table's parts go.
  final AppTableGeometry geometry;

  /// The rows' vertical scroll, which moves where the last row ends.
  final ScrollController vertical;

  /// The rows' horizontal scroll, which the bar shows.
  final ScrollController horizontal;

  /// Whether the rows are wider than the pane.
  final bool scrollsHorizontally;

  /// The track's colour.
  final Color trackColour;

  /// The bar's colour.
  final Color thumb;

  /// The rows and the vertical scrollbar.
  final Widget scrollers;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: vertical,
    child: scrollers,
    builder: (context, child) {
      final offset = vertical.hasClients ? vertical.offset : 0.0;
      final barGap = geometry.horizontalLane == 0
          ? 0.0
          : math.max(
              0.0,
              geometry.contentHeight -
                  geometry.headerViewport -
                  geometry.rowsEnd(offset),
            );
      return Stack(
        children: [
          if (geometry.horizontalLane > 0)
            PositionedDirectional(
              start: geometry.sideGap,
              end: geometry.sideGap,
              bottom: barGap,
              height: geometry.horizontalLane,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: trackColour,
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(kCardCornerRadius),
                  ),
                ),
              ),
            ),
          RawScrollbar(
            controller: horizontal,
            thumbVisibility: scrollsHorizontally,
            thickness: AppTableLayout.scrollbarThickness,
            scrollbarOrientation: ScrollbarOrientation.bottom,
            // Explicit, because a scrollbar insets itself by the ambient
            // MediaQuery padding otherwise, and the floating controls add
            // their room to that.
            padding: EdgeInsets.only(bottom: barGap),
            thumbColor: thumb,
            notificationPredicate: (notification) =>
                notification.metrics.axis == Axis.horizontal,
            child: child ?? const SizedBox.shrink(),
          ),
        ],
      );
    },
  );
}

/// The table inside its rounded corners: the heading strip above the rows,
/// with the scrollbars in their lanes.
class AppTableBody extends StatelessWidget {
  /// The table of [heading] over [rows].
  const AppTableBody({
    super.key,
    required this.geometry,
    required this.layout,
    required this.horizontal,
    required this.vertical,
    required this.headingVertical,
    required this.thumb,
    required this.trackColour,
    required this.heading,
    required this.rows,
  });

  /// Where the table's parts go.
  final AppTableGeometry geometry;

  /// The table's resolved layout.
  final AppTableLayout layout;

  /// The rows' horizontal scroll.
  final ScrollController horizontal;

  /// The rows' vertical scroll.
  final ScrollController vertical;

  /// The heading's own scroll, when it is cut short.
  final ScrollController headingVertical;

  /// The scrollbars' colour.
  final Color thumb;

  /// The colour of the scrollbars' lanes.
  final Color trackColour;

  /// The heading row.
  final Widget heading;

  /// The rows, or what stands in for them.
  final Widget rows;

  @override
  Widget build(BuildContext context) => ClipRRect(
    clipper: _TableCornerClipper(
      horizontalInset: geometry.sideGap,
      radius: kCardCornerRadius,
    ),
    child: Column(
      children: [
        AppTableHeadingStrip(
          geometry: geometry,
          layout: layout,
          horizontal: horizontal,
          headingVertical: headingVertical,
          heading: heading,
        ),
        Expanded(
          // Each bar's box has to be the viewport it describes, and they want
          // different ones: the horizontal bar paints in the bottom lane, the
          // vertical bar must not count it. So the horizontal one takes the
          // outside and the lane is spent before the vertical one begins. The
          // rows' colour also fills the bars' lanes, so the bars sit on the
          // table rather than floating over the backdrop.
          child: Stack(
            children: [
              PositionedDirectional(
                end: geometry.sideGap,
                top: 0,
                bottom: geometry.horizontalLane,
                width: geometry.lane,
                child: AppTableRowsLane(
                  geometry: geometry,
                  vertical: vertical,
                  colour: trackColour,
                ),
              ),
              AppTableHorizontalBar(
                geometry: geometry,
                vertical: vertical,
                horizontal: horizontal,
                scrollsHorizontally: layout.scrollsHorizontally,
                trackColour: trackColour,
                thumb: thumb,
                scrollers: AppTableScrollers(
                  geometry: geometry,
                  layout: layout,
                  horizontal: horizontal,
                  vertical: vertical,
                  thumb: thumb,
                  rows: rows,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The rows, built as they scroll into view, or [empty] when there are none.
class AppTableRowList extends StatelessWidget {
  /// The [rowCount] rows, each [rowHeight] tall, built by [rowAt].
  const AppTableRowList({
    super.key,
    required this.vertical,
    required this.rowCount,
    required this.rowHeight,
    required this.endPadding,
    required this.empty,
    required this.rowAt,
  });

  /// The rows' vertical scroll.
  final ScrollController vertical;

  /// How many rows there are.
  final int rowCount;

  /// Each row's height.
  final double rowHeight;

  /// The room kept below the last row for the floating controls.
  final double endPadding;

  /// What to show when there are no rows, if anything.
  final Widget? empty;

  /// Builds the row at an index.
  final Widget Function(int index) rowAt;

  @override
  Widget build(BuildContext context) => rowCount == 0 && empty != null
      ? SingleChildScrollView(controller: vertical, child: empty)
      : ListView.builder(
          controller: vertical,
          primary: false,
          padding: EdgeInsets.only(bottom: endPadding),
          itemExtent: rowHeight,
          itemCount: rowCount,
          itemBuilder: (context, index) => rowAt(index),
        );
}

/// Rounds the table's own corners. The pane around a narrow table is wider
/// than the table, so the clip is inset by the gap either side to follow it.
class _TableCornerClipper extends CustomClipper<RRect> {
  const _TableCornerClipper({
    required this.horizontalInset,
    required this.radius,
  });

  final double horizontalInset;
  final double radius;

  @override
  RRect getClip(Size size) => RRect.fromLTRBR(
    horizontalInset,
    0,
    size.width - horizontalInset,
    size.height,
    Radius.circular(radius),
  );

  @override
  bool shouldReclip(_TableCornerClipper oldClipper) =>
      oldClipper.horizontalInset != horizontalInset ||
      oldClipper.radius != radius;
}
