import 'package:daufootytipping/theme_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'app_table.dart';

/// One row of an AppTable, or its heading when [row] is null: the scrolling
/// cells, with the frozen leading cells held over them at the horizontal
/// offset.
class AppTableRowView extends StatelessWidget {
  /// The row [row] of a table laid out as [layout], or its heading.
  const AppTableRowView({
    super.key,
    required this.row,
    required this.layout,
    required this.columns,
    required this.horizontal,
    required this.headingStyle,
    required this.cellStyle,
    required this.cellWidths,
    required this.sort,
    required this.onSort,
  });

  /// The row, or null for the heading.
  final AppRow? row;

  /// The table's resolved layout.
  final AppTableLayout layout;

  /// The table's columns.
  final List<AppColumn> columns;

  /// The table's horizontal scroll, which the frozen cells hold still against.
  final ScrollController horizontal;

  /// The heading's text style.
  final TextStyle headingStyle;

  /// The cells' text style.
  final TextStyle cellStyle;

  /// Each text cell's measured width, to tell when its text is cut short.
  final Map<AppCell, double> cellWidths;

  /// The column the rows are sorted on, if any.
  final AppSort? sort;

  /// Sorts on a column, if the table can be sorted.
  final void Function(int column, bool ascending)? onSort;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = this.row;
    final colour = row == null
        ? Colors.transparent
        : Color.alphaBlend(
            row.colour ?? Colors.transparent,
            theme.colorScheme.surface,
          );
    final height = row == null ? layout.headerHeight : layout.rowHeight;
    final scrollingCells = _RowSurface(
      colour: colour,
      onTap: row?.onTap,
      divider: theme.dividerColor,
      frozen: false,
      child: Row(
        children: [
          SizedBox(width: layout.frozenWidth),
          for (var i = layout.frozenLeading; i < columns.length; i++)
            _RowCell(row: this, column: i, height: height),
        ],
      ),
    );
    final frozenCells = _RowSurface(
      colour: colour,
      onTap: row?.onTap,
      divider: theme.dividerColor,
      frozen: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < layout.frozenLeading; i++)
            _RowCell(row: this, column: i, height: height),
        ],
      ),
    );
    return Semantics(
      container: true,
      button: row?.onTap != null,
      onTap: row?.onTap,
      child: SizedBox(
        key: row?.key,
        height: height,
        child: _FrozenOverlay(
          horizontal: horizontal,
          layout: layout,
          scrollingCells: scrollingCells,
          frozenCells: frozenCells,
        ),
      ),
    );
  }
}

/// One cell of a row, the width of its column: a heading or a body cell.
class _RowCell extends StatelessWidget {
  const _RowCell({
    required this.row,
    required this.column,
    required this.height,
  });

  final AppTableRowView row;
  final int column;
  final double height;

  @override
  Widget build(BuildContext context) {
    final AppTableRowView view = row;
    final AppRow? appRow = view.row;
    return SizedBox(
      width: view.layout.widths[column],
      height: height,
      child: appRow == null
          ? AppTableHeadingCell(
              column: view.columns[column],
              index: column,
              layout: view.layout,
              style: view.headingStyle,
              sort: view.sort,
              onSort: view.onSort,
            )
          : AppTableBodyCell(
              cell: appRow.cells[column],
              column: view.columns[column],
              index: column,
              layout: view.layout,
              style: view.cellStyle,
              measuredWidth: view.cellWidths[appRow.cells[column]] ?? 0,
            ),
    );
  }
}

/// The scrolling cells, with the frozen ones held over them against the
/// horizontal scroll.
class _FrozenOverlay extends StatelessWidget {
  const _FrozenOverlay({
    required this.horizontal,
    required this.layout,
    required this.scrollingCells,
    required this.frozenCells,
  });

  final ScrollController horizontal;
  final AppTableLayout layout;
  final Widget scrollingCells;
  final Widget frozenCells;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: horizontal,
    builder: (context, child) {
      final offset = horizontal.hasClients
          ? horizontal.offset.clamp(
              0.0,
              (layout.contentWidth - layout.viewportWidth).clamp(
                0.0,
                double.infinity,
              ),
            )
          : 0.0;
      return Stack(
        children: [
          scrollingCells,
          if (layout.frozenLeading > 0)
            PositionedDirectional(
              start: offset,
              top: 0,
              bottom: 0,
              child: frozenCells,
            ),
        ],
      );
    },
  );
}

/// A row's colour, tap and divider, under one half of its cells.
class _RowSurface extends StatelessWidget {
  const _RowSurface({
    required this.colour,
    required this.onTap,
    required this.divider,
    required this.frozen,
    required this.child,
  });

  final Color colour;
  final VoidCallback? onTap;
  final Color divider;

  /// Whether these are the frozen cells, which leave focus to the scrolling
  /// half so the row is focused once.
  final bool frozen;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: colour,
    child: InkWell(
      excludeFromSemantics: true,
      canRequestFocus: !frozen && onTap != null,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: divider)),
        ),
        child: child,
      ),
    ),
  );
}

/// A column's heading: its label, upright or turned on its side, with the
/// sort arrow when the rows are sorted on it.
class AppTableHeadingCell extends StatelessWidget {
  /// The heading of [column], the [index]th.
  const AppTableHeadingCell({
    super.key,
    required this.column,
    required this.index,
    required this.layout,
    required this.style,
    required this.sort,
    required this.onSort,
  });

  /// The column headed.
  final AppColumn column;

  /// The column's place in the table.
  final int index;

  /// The table's resolved layout.
  final AppTableLayout layout;

  /// The heading's text style.
  final TextStyle style;

  /// The column the rows are sorted on, if any.
  final AppSort? sort;

  /// Sorts on a column, if the table can be sorted.
  final void Function(int column, bool ascending)? onSort;

  @override
  Widget build(BuildContext context) {
    final sort = this.sort;
    final bool selected = sort?.column == index;
    final bool? sortedAscending = selected ? sort?.ascending == true : null;
    // A tap reverses the sort, or opens a column the way it is read.
    final bool ascending = selected
        ? !(sort?.ascending ?? false)
        : !column.descendingFirst;
    final onSort = this.onSort;
    final bool sortable = column.sortable && onSort != null;
    return Semantics(
      container: true,
      sortKey: OrdinalSortKey(index.toDouble()),
      header: true,
      button: sortable,
      label: column.label,
      value: switch (sortedAscending) {
        true => AppTable.sortAscendingLabel,
        false => AppTable.sortDescendingLabel,
        null => null,
      },
      child: Tooltip(
        message: column.label,
        child: InkWell(
          onTap: sortable ? () => onSort(index, ascending) : null,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: layout.padding,
              vertical: 8,
            ),
            child: Align(
              alignment: column.numeric
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: ExcludeSemantics(
                child: _HeadingLabel(
                  column: column,
                  style: style,
                  rotated: layout.headings[index] == AppHeadingLayout.rotated,
                  indicator: _SortIndicator(ascending: sortedAscending),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The arrow beside a sorted column's heading, or the room for it.
class _SortIndicator extends StatelessWidget {
  const _SortIndicator({required this.ascending});

  /// Which way the column is sorted, or null if the rows are not sorted on it.
  final bool? ascending;

  @override
  Widget build(BuildContext context) {
    final ascending = this.ascending;
    return SizedBox(
      width: AppTableLayout.sortIconSize,
      height: AppTableLayout.sortIconSize,
      child: ascending == null
          ? null
          : ExcludeSemantics(
              child: Icon(
                color: kTableHeaderTextColor,
                ascending ? Icons.arrow_upward : Icons.arrow_downward,
                size: AppTableLayout.sortIconSize,
              ),
            ),
    );
  }
}

/// A heading's text and sort arrow, laid out as the column needs.
class _HeadingLabel extends StatelessWidget {
  const _HeadingLabel({
    required this.column,
    required this.style,
    required this.rotated,
    required this.indicator,
  });

  final AppColumn column;
  final TextStyle style;

  /// Whether the heading is turned on its side to keep a narrow column narrow.
  final bool rotated;
  final Widget indicator;

  @override
  Widget build(BuildContext context) {
    if (rotated) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotatedBox(quarterTurns: 3, child: Text(column.label, style: style)),
          if (column.sortable) ...[
            const SizedBox(height: AppTableLayout.sortGap),
            indicator,
          ],
        ],
      );
    }
    // The indicator sits on the side away from the edge the column aligns to,
    // so the heading's text lines up with the values beneath it rather than
    // being held off that edge by the arrow.
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (column.sortable && column.numeric) ...[
          indicator,
          const SizedBox(width: AppTableLayout.sortGap),
        ],
        Flexible(child: Text(column.label, style: style)),
        if (column.sortable && !column.numeric) ...[
          const SizedBox(width: AppTableLayout.sortGap),
          indicator,
        ],
      ],
    );
  }
}

/// One cell of a row: its text, or the widget it carries, with a tooltip when
/// the text is cut short or there is no text to read.
class AppTableBodyCell extends StatelessWidget {
  /// The [index]th cell, [cell], under [column].
  const AppTableBodyCell({
    super.key,
    required this.cell,
    required this.column,
    required this.index,
    required this.layout,
    required this.style,
    required this.measuredWidth,
  });

  /// The cell shown.
  final AppCell cell;

  /// The cell's column.
  final AppColumn column;

  /// The column's place in the table.
  final int index;

  /// The table's resolved layout.
  final AppTableLayout layout;

  /// The cell's text style, before the cell's own.
  final TextStyle style;

  /// The width the cell's text was measured at.
  final double measuredWidth;

  @override
  Widget build(BuildContext context) {
    final value = cell.text;
    Widget child = value == null
        ? SizedBox.fromSize(size: cell.intrinsicSize, child: cell.child)
        : _CellText(text: value, cell: cell, column: column, style: style);
    final shortened =
        value != null &&
        measuredWidth > layout.widths[index] - layout.padding * 2 + 0.01;
    if (shortened || value == null) {
      child = Tooltip(message: cell.semanticLabel, child: child);
    }
    return Semantics(
      container: true,
      sortKey: OrdinalSortKey(index.toDouble()),
      label: cell.semanticLabel,
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: layout.padding, vertical: 8),
        child: Align(
          alignment: column.numeric
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: child,
        ),
      ),
    );
  }
}

/// A cell's text, up to its number of lines, after its leading widget.
class _CellText extends StatelessWidget {
  const _CellText({
    required this.text,
    required this.cell,
    required this.column,
    required this.style,
  });

  final String text;
  final AppCell cell;
  final AppColumn column;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final Widget lines = cell.maxLines == 1
        ? _CellLine(text: text, cell: cell, column: column, style: style)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: column.numeric
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              for (final (lineIndex, line)
                  in text.split('\n').take(cell.maxLines).indexed)
                _CellLine(
                  text: line,
                  cell: cell,
                  column: column,
                  style: style,
                  later: lineIndex > 0,
                ),
            ],
          );
    final leading = cell.leading;
    if (leading == null) return lines;
    return Row(
      children: [
        SizedBox.fromSize(size: cell.leadingSize, child: leading),
        const SizedBox(width: 8),
        Expanded(child: lines),
      ],
    );
  }
}

/// One line of a cell's text, on one line however long.
class _CellLine extends StatelessWidget {
  const _CellLine({
    required this.text,
    required this.cell,
    required this.column,
    required this.style,
    this.later = false,
  });

  final String text;
  final AppCell cell;
  final AppColumn column;
  final TextStyle style;

  /// Whether this is a line after the first, which may be styled apart.
  final bool later;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: later
        ? style.merge(cell.style).merge(cell.laterLinesStyle)
        : style.merge(cell.style),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textAlign: column.numeric ? TextAlign.end : TextAlign.start,
  );
}
