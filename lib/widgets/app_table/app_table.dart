import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_style.dart';
import 'package:flutter/material.dart';

import 'app_table_layout.dart';
import 'app_table_row.dart';
import 'app_table_viewport.dart';

import 'package:daufootytipping/widgets/app_under_controls_area.dart';

import 'app_table_models.dart';

export 'app_table_frame.dart';
export 'app_table_layout.dart';
export 'app_table_models.dart';

/// Content-sized table with a sticky header and frozen leading columns.
/// Requires bounded width and, unless it fits its rows, height. Sorting and row data are caller-owned.
/// Replace row/column lists when content changes; do not mutate them in place.
class AppTable extends StatefulWidget {
  const AppTable({
    super.key,
    required this.columns,
    required this.rows,
    this.frozenLeading = 1,
    this.sort,
    this.onSort,
    this.empty,
    this.fitToRows = false,
    this.scrollbarColour,
  });
  final List<AppColumn> columns;
  final List<AppRow> rows;
  final int frozenLeading;
  final AppSort? sort;
  final void Function(int column, bool ascending)? onSort;
  final Widget? empty;

  /// Sizes the table to its rows instead of filling the height it is given, for
  /// a section of a page that scrolls as a whole. It never scrolls its rows, so
  /// it has no scrollbar lane beside them and keeps the width.
  final bool fitToRows;

  /// The colour of the scrollbars: a league's own, on a page about that league.
  /// The NRL green where the table is not about one.
  final Color? scrollbarColour;

  /// Localizable descriptions for assistive technology.
  static const String sortAscendingLabel = 'Ascending';
  static const String sortDescendingLabel = 'Descending';

  @override
  State<AppTable> createState() => _AppTableState();
}

class _AppTableState extends State<AppTable> {
  final _horizontal = ScrollController();
  final _vertical = ScrollController();
  final _headingVertical = ScrollController();
  final _measurements = AppTableMeasurementCache();

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    _headingVertical.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final heading = body.copyWith(
      fontWeight: FontWeight.w700,
      color: kTableHeaderTextColor,
    );
    final metrics = _measurements.measure(
      columns: widget.columns,
      rows: widget.rows,
      textScaler: MediaQuery.textScalerOf(context),
      headingStyle: heading,
      cellStyle: body,
      direction: Directionality.of(context),
    );
    // The green of the floating nav buttons, so the bars read as part of the
    // same controls. A page about one league can pass its own colour.
    final thumb =
        widget.scrollbarColour ?? AppGlassStyle.of(context).selectedFill;
    // The lanes a bar runs in are a shade off the rows, so the bar sits on a
    // track of its own rather than melting into a white or shaded row.
    final trackColour = Color.alphaBlend(
      theme.colorScheme.onSurface.withValues(alpha: 0.08),
      theme.colorScheme.surface,
    );
    return _AppTableLaidOut(
      table: widget,
      metrics: metrics,
      headingStyle: heading,
      cellStyle: body,
      thumb: thumb,
      trackColour: trackColour,
      horizontal: _horizontal,
      vertical: _vertical,
      headingVertical: _headingVertical,
    );
  }
}

/// The table laid out in the box it is given.
class _AppTableLaidOut extends StatelessWidget {
  const _AppTableLaidOut({
    required this.table,
    required this.metrics,
    required this.headingStyle,
    required this.cellStyle,
    required this.thumb,
    required this.trackColour,
    required this.horizontal,
    required this.vertical,
    required this.headingVertical,
  });

  final AppTable table;
  final AppTableMetrics metrics;
  final TextStyle headingStyle;
  final TextStyle cellStyle;
  final Color thumb;
  final Color trackColour;
  final ScrollController horizontal;
  final ScrollController vertical;
  final ScrollController headingVertical;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      if (!table.fitToRows && !bounds.hasBoundedHeight) {
        throw FlutterError(
          'AppTable requires a bounded height, for example an Expanded child.',
        );
      }
      final layout = AppTableLayout.resolve(
        metrics: metrics,
        width: bounds.maxWidth,
        frozenLeading: table.frozenLeading,
        scrollsVertically: !table.fitToRows,
      );
      final geometry = AppTableGeometry.resolve(
        layout: layout,
        bounds: bounds,
        rowCount: table.rows.length,
        fitToRows: table.fitToRows,
        endPadding: table.fitToRows ? 0.0 : AppScrollEndPadding.of(context),
      );
      AppTableRowView rowView(AppRow? row) => AppTableRowView(
        row: row,
        layout: layout,
        columns: table.columns,
        horizontal: horizontal,
        headingStyle: headingStyle,
        cellStyle: cellStyle,
        cellWidths: metrics.cellWidths,
        sort: table.sort,
        onSort: table.onSort,
      );
      final body = AppTableBody(
        geometry: geometry,
        layout: layout,
        horizontal: horizontal,
        vertical: vertical,
        headingVertical: headingVertical,
        thumb: thumb,
        trackColour: trackColour,
        heading: rowView(null),
        rows: AppTableRowList(
          vertical: vertical,
          rowCount: table.rows.length,
          rowHeight: layout.rowHeight,
          endPadding: geometry.endPadding,
          empty: table.empty,
          rowAt: (index) => rowView(table.rows[index]),
        ),
      );
      return table.fitToRows
          ? SizedBox(height: geometry.availableHeight, child: body)
          : body;
    },
  );
}
