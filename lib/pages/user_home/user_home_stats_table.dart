import 'package:daufootytipping/models/tipper.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/view_models/stats_viewmodel.dart';
import 'package:daufootytipping/view_models/tippers_viewmodel.dart';
import 'package:daufootytipping/widgets/app_content_width.dart';
import 'package:daufootytipping/widgets/app_table/app_table.dart';
import 'package:daufootytipping/widgets/app_under_controls_area.dart';
import 'package:daufootytipping/widgets/live_scores_warning_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

/// How a [StatsTable] renders when there are no rows to show.
sealed class StatsTableEmpty {
  const StatsTableEmpty();

  /// Renders the empty [AppTable] inside [AppTableFrame].
  const factory StatsTableEmpty.table() = _EmptyAppTable;

  /// Replaces the table inside [AppTableFrame] with [child].
  const factory StatsTableEmpty.inFrame(Widget child) = _EmptyInFrame;

  /// Renders only the heading without [AppTableFrame] or [AppTable].
  const factory StatsTableEmpty.headingOnly() = _EmptyHeadingOnly;
}

final class _EmptyAppTable extends StatsTableEmpty {
  const _EmptyAppTable();
}

final class _EmptyInFrame extends StatsTableEmpty {
  const _EmptyInFrame(this.child);

  final Widget child;
}

final class _EmptyHeadingOnly extends StatsTableEmpty {
  const _EmptyHeadingOnly();
}

/// Shared sortable, cached stats table backed by the current comp's
/// [StatsViewModel] on [DAUCompsViewModel].
class StatsTable<T> extends StatefulWidget {
  /// Creates a stats table driven by [DAUCompsViewModel.statsViewModel].
  const StatsTable({
    super.key,
    required this.columns,
    required this.sortKeys,
    required this.tieBreakKeys,
    required this.initialSort,
    required this.entries,
    required this.shownValues,
    required this.buildRow,
    required this.heading,
    this.empty = const StatsTableEmpty.table(),
    this.showBanner = false,
    this.frozenLeading = 1,
    this.bandBy,
  }) : assert(
         columns.length == sortKeys.length,
         'sortKeys must have one entry per column',
       );

  /// Column definitions rendered by [AppTable].
  final List<AppColumn> columns;

  /// Sort key extractors indexed by column.
  ///
  /// Whether a column heading can be tapped comes from [AppColumn.sortable];
  /// a `null` extractor here falls straight through to [tieBreakKeys] if that
  /// column becomes the active sort.
  final List<Comparable<Object> Function(T)?> sortKeys;

  /// Ascending tie-break keys evaluated in order after the active sort column.
  final List<Comparable<Object> Function(T)> tieBreakKeys;

  /// Column and direction applied when the table first mounts.
  final AppSort initialSort;

  /// Returns the entries to sort and render for the active [StatsViewModel].
  final List<T> Function(StatsViewModel stats) entries;

  /// Snapshot of everything a row displays and passes to its callbacks (such as
  /// `onTap`), used to preserve row-list identity across unchanged notifications
  /// and resizes while rebuilding whenever visible values or interaction inputs
  /// change.
  final List<Object?> Function(T entry) shownValues;

  /// Builds an [AppRow] for a sorted [entry]. When [bandBy] is set, returning a
  /// `null` row colour lets [StatsTable] apply the alternating band tint.
  final AppRow Function(
    BuildContext context,
    T entry,
    Tipper selectedTipper,
    Color highlight,
  )
  buildRow;

  /// Builds the [AppTableHeading] for the current [StatsViewModel] (or `null`).
  final Widget Function(StatsViewModel? stats) heading;

  /// How the page renders when there are no rows to display.
  final StatsTableEmpty empty;

  /// Whether to show [LiveScoresWarningCard] above the table.
  final bool showBanner;

  /// Number of leading columns kept frozen during horizontal scrolling.
  final int frozenLeading;

  /// Optional grouping key whose changes toggle alternating row band colours.
  final Object? Function(T entry)? bandBy;

  @override
  State<StatsTable<T>> createState() => _StatsTableState<T>();
}

class _StatsTableState<T> extends State<StatsTable<T>> {
  static const Object _noBand = Object();

  /// Passes on every stats change, and swaps in a new stats view model when
  /// the comp changes, so the table always reads the current one.
  final DAUCompsViewModel _dauCompsViewModel = di<DAUCompsViewModel>();

  late int _sortColumnIndex = widget.initialSort.column;
  late bool _isAscending = widget.initialSort.ascending;

  List<Object?> _renderedValues = const [];
  List<AppRow> _rows = const [];

  List<T> _sortedEntries(StatsViewModel? stats) {
    if (stats == null) return const [];
    return List<T>.of(widget.entries(stats))..sort(_compare);
  }

  int _compare(T a, T b) {
    final primary = _sortColumnIndex < widget.sortKeys.length
        ? widget.sortKeys[_sortColumnIndex]
        : null;
    if (primary != null) {
      final order = _isAscending
          ? primary(a).compareTo(primary(b))
          : primary(b).compareTo(primary(a));
      if (order != 0) return order;
    }
    for (final tieKey in widget.tieBreakKeys) {
      final order = tieKey(a).compareTo(tieKey(b));
      if (order != 0) return order;
    }
    return 0;
  }

  List<AppRow> _tableRows(BuildContext context, List<T> sorted) {
    if (sorted.isEmpty) {
      _renderedValues = const [];
      _rows = const [];
      return _rows;
    }
    final selectedTipper = di<TippersViewModel>().selectedTipper;
    final highlight = appSelectionColor(context);
    final bandBy = widget.bandBy;
    final bandColour = bandBy == null
        ? null
        : Theme.of(context).colorScheme.surfaceContainerHigh;
    final style =
        Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    // Snapshot primitives rather than mutable entries (plus text metrics used
    // to size custom widget cells). Unchanged notifications and resizing retain
    // the row list and AppTable's measured content.
    final values = <Object?>[
      selectedTipper,
      highlight,
      bandColour,
      style,
      scaler,
      direction,
      for (final entry in sorted) ...[
        ...widget.shownValues(entry),
        if (bandBy != null) bandBy(entry),
      ],
    ];
    if (listEquals(_renderedValues, values)) return _rows;
    _renderedValues = values;
    _rows = _buildRows(context, sorted, selectedTipper, highlight, bandColour);
    return _rows;
  }

  List<AppRow> _buildRows(
    BuildContext context,
    List<T> sorted,
    Tipper selectedTipper,
    Color highlight,
    Color? bandColour,
  ) {
    final bandBy = widget.bandBy;
    Object? lastBand = _noBand;
    var useTransparentBand = false;
    return [
      for (final entry in sorted)
        () {
          final built = widget.buildRow(
            context,
            entry,
            selectedTipper,
            highlight,
          );
          if (bandBy == null) return built;
          final key = bandBy(entry);
          if (key != lastBand) {
            useTransparentBand = !useTransparentBand;
            lastBand = key;
          }
          if (built.colour != null) return built;
          return AppRow(
            key: built.key,
            colour: useTransparentBand ? Colors.transparent : bandColour,
            onTap: built.onTap,
            cells: built.cells,
          );
        }(),
    ];
  }

  void _onSort(int columnIndex, bool ascending) {
    if (columnIndex < 0 || columnIndex >= widget.columns.length) return;
    setState(() {
      _sortColumnIndex = columnIndex;
      _isAscending = ascending;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AppUnderControlsArea(
        child: ListenableBuilder(
          listenable: _dauCompsViewModel,
          builder: (context, _) {
            final stats = _dauCompsViewModel.statsViewModel;
            final rows = _tableRows(context, _sortedEntries(stats));
            return _StatsTableFrameView(
              heading: widget.heading(stats),
              columns: widget.columns,
              rows: rows,
              frozenLeading: widget.frozenLeading,
              sort: AppSort(column: _sortColumnIndex, ascending: _isAscending),
              onSort: _onSort,
              banner: widget.showBanner ? const LiveScoresWarningCard() : null,
              empty: widget.empty,
            );
          },
        ),
      ),
    );
  }
}

/// Renders either the heading-only empty view or the framed table.
class _StatsTableFrameView extends StatelessWidget {
  const _StatsTableFrameView({
    required this.heading,
    required this.columns,
    required this.rows,
    required this.frozenLeading,
    required this.sort,
    required this.onSort,
    required this.banner,
    required this.empty,
  });

  final Widget heading;
  final List<AppColumn> columns;
  final List<AppRow> rows;
  final int frozenLeading;
  final AppSort sort;
  final void Function(int column, bool ascending) onSort;
  final Widget? banner;
  final StatsTableEmpty empty;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      switch (empty) {
        case _EmptyHeadingOnly():
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kFormContentWidth),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: heading,
              ),
            ),
          );
        case _EmptyInFrame(:final child):
          return AppTableFrame(
            columns: columns,
            rows: rows,
            frozenLeading: frozenLeading,
            banner: banner,
            heading: heading,
            table: child,
          );
        case _EmptyAppTable():
          break;
      }
    }
    return AppTableFrame(
      columns: columns,
      rows: rows,
      frozenLeading: frozenLeading,
      banner: banner,
      heading: heading,
      table: Padding(
        padding: const EdgeInsets.all(5.0),
        child: AppTable(
          columns: columns,
          rows: rows,
          frozenLeading: frozenLeading,
          sort: sort,
          onSort: onSort,
        ),
      ),
    );
  }
}
