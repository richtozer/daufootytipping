import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_table_models.dart';

enum AppHeadingLayout { horizontal, wrapped, rotated }

/// Width-independent content metrics. Row/column lists must be replaced, not
/// mutated in place, when content changes. Custom sizes use the current scale.
class AppTableMetrics {
  AppTableMetrics._({
    required this.columns,
    required this.content,
    required this.minimum,
    required this.headingSizes,
    required this.cellWidths,
    required this.rowHeight,
    required this.textScaler,
    required this.headingStyle,
    required this.direction,
  });
  final List<AppColumn> columns;
  final List<double> content;
  final List<double> minimum;
  final List<Size> headingSizes;
  final Map<AppCell, double> cellWidths;
  final double rowHeight;
  final TextScaler textScaler;
  final TextStyle headingStyle;
  final TextDirection direction;

  /// Measures every cell of [rows] once, so that resizing only resolves
  /// widths from the result.
  static AppTableMetrics extract({
    required List<AppColumn> columns,
    required List<AppRow> rows,
    required TextScaler textScaler,
    required TextStyle headingStyle,
    required TextStyle cellStyle,
    TextDirection direction = TextDirection.ltr,
  }) {
    if (columns.isEmpty ||
        rows.any((row) => row.cells.length != columns.length)) {
      throw ArgumentError(
        'AppTable needs columns and matching row cell counts.',
      );
    }
    final measurer = _TextMeasurer(direction, textScaler);
    try {
      final headingSizes = [
        for (final column in columns) measurer.size(column.label, headingStyle),
      ];
      final content = List<double>.filled(columns.length, 0);
      final minimum = List<double>.filled(columns.length, 0);
      final cellWidths = <AppCell, double>{};
      var rowHeight = math.max(
        48.0,
        measurer.size('Mg', cellStyle).height + 16,
      );
      for (final row in rows) {
        for (var index = 0; index < columns.length; index++) {
          final cell = row.cells[index];
          final style = cellStyle.merge(cell.style);
          final leading = cell.leading == null
              ? 0.0
              : cell.leadingSize.width + 8;
          final size = _cellSize(cell, style, measurer);
          cellWidths[cell] = size.width + leading;
          content[index] = math.max(content[index], size.width + leading);
          minimum[index] = math.max(
            minimum[index],
            cell.text == null || columns[index].numeric
                ? size.width + leading
                : math.min(size.width, measurer.size('MMMM', style).width) +
                      leading,
          );
          rowHeight = math.max(
            rowHeight,
            math.max(size.height, cell.leadingSize.height) + 16,
          );
        }
      }
      return AppTableMetrics._(
        columns: List.unmodifiable(columns),
        content: List.unmodifiable(content),
        minimum: List.unmodifiable(minimum),
        headingSizes: List.unmodifiable(headingSizes),
        cellWidths: Map.unmodifiable(cellWidths),
        rowHeight: rowHeight,
        textScaler: textScaler,
        headingStyle: headingStyle,
        direction: direction,
      );
    } finally {
      measurer.dispose();
    }
  }

  /// The size of [cell]'s content, without its leading widget. A cell whose
  /// later lines have a style of their own is measured line by line.
  static Size _cellSize(AppCell cell, TextStyle style, _TextMeasurer measurer) {
    final value = cell.text;
    final TextStyle? laterLinesStyle = cell.laterLinesStyle;
    final Size size;
    if (value == null) {
      size = cell.intrinsicSize;
    } else if (laterLinesStyle == null || !value.contains('\n')) {
      size = measurer.size(value, style);
    } else {
      final lines = value.split('\n').take(cell.maxLines).toList();
      final sizes = [
        measurer.size(lines.first, style),
        for (final line in lines.skip(1))
          measurer.size(line, style.merge(laterLinesStyle)),
      ];
      size = Size(
        sizes.map((lineSize) => lineSize.width).reduce(math.max),
        sizes.fold(0.0, (sum, lineSize) => sum + lineSize.height),
      );
    }
    if (!size.width.isFinite ||
        !size.height.isFinite ||
        size.width < 0 ||
        size.height < 0) {
      throw ArgumentError(
        'Custom cell dimensions must be finite and non-negative.',
      );
    }
    return size;
  }
}

/// Lays out text once per value, style and width, and remembers the size.
class _TextMeasurer {
  _TextMeasurer(TextDirection direction, TextScaler textScaler)
    : _painter = TextPainter(textDirection: direction, textScaler: textScaler);

  final TextPainter _painter;
  final Map<(String, TextStyle, double), Size> _sizes = {};

  /// The size of [value] in [style], wrapped at [maxWidth].
  Size size(
    String value,
    TextStyle style, [
    double maxWidth = double.infinity,
  ]) => _sizes.putIfAbsent((value, style, maxWidth), () {
    _painter.text = TextSpan(text: value, style: style);
    _painter.layout(maxWidth: math.max(1, maxWidth));
    return _painter.size;
  });

  void dispose() => _painter.dispose();
}

/// Single-entry cache; resizing and interaction-only rebuilds reuse extraction.
/// Callers must provide new lists when rows, cells or columns change.
class AppTableMeasurementCache {
  Object? _key;
  AppTableMetrics? _metrics;

  AppTableMetrics measure({
    required List<AppColumn> columns,
    required List<AppRow> rows,
    required TextScaler textScaler,
    required TextStyle headingStyle,
    required TextStyle cellStyle,
    TextDirection direction = TextDirection.ltr,
  }) {
    final key = (columns, rows, textScaler, headingStyle, cellStyle, direction);
    final cached = _metrics;
    if (key == _key && cached != null) return cached;
    final measured = AppTableMetrics.extract(
      columns: columns,
      rows: rows,
      textScaler: textScaler,
      headingStyle: headingStyle,
      cellStyle: cellStyle,
      direction: direction,
    );
    _key = key;
    _metrics = measured;
    return measured;
  }
}

/// Pure sizing result shared by heading, body and frozen cells.
class AppTableLayout {
  AppTableLayout._({
    required this.widths,
    required this.headings,
    required this.padding,
    required this.headerHeight,
    required this.rowHeight,
    required this.viewportWidth,
    required this.frozenLeading,
  });

  /// The scrollbar's thickness, and the lane it runs in: no wider than the bar,
  /// so the bar fills its lane rather than sitting against one edge of it.
  static const scrollbarThickness = 8.0;
  static const scrollbarLane = scrollbarThickness;
  static const sortIconSize = 18.0;
  static const sortGap = 4.0;
  final List<double> widths;
  final List<AppHeadingLayout> headings;
  final double padding;
  final double headerHeight;
  final double rowHeight;
  final double viewportWidth;
  final int frozenLeading;
  double get contentWidth => widths.fold(0, (sum, width) => sum + width);
  double get frozenWidth =>
      widths.take(frozenLeading).fold(0, (sum, width) => sum + width);
  bool get scrollsHorizontally => contentWidth > viewportWidth + 0.01;

  /// Resolve widths from cached content without visiting any rows.
  static AppTableLayout resolve({
    required AppTableMetrics metrics,
    required double width,
    int frozenLeading = 1,

    /// Whether the rows scroll, and so need a lane for the bar beside them. A
    /// table that is as tall as its rows has none, and keeps the width.
    bool scrollsVertically = true,
  }) {
    if (!width.isFinite || width <= scrollbarLane) {
      throw ArgumentError(
        'AppTable needs columns and a finite width greater than its scrollbar lane.',
      );
    }
    if (frozenLeading < 0 || frozenLeading > metrics.columns.length) {
      throw ArgumentError('Invalid frozen column count or row cell count.');
    }
    final viewport = width - (scrollsVertically ? scrollbarLane : 0);
    final resolver = _WidthResolver(metrics, viewport);
    try {
      resolver
        ..fitPadding()
        ..compactHeadings()
        ..turnNumericHeadingsTogether()
        ..shortenTextColumns();
      return AppTableLayout._(
        widths: List.unmodifiable(resolver.widths),
        headings: List.unmodifiable(resolver.headings),
        padding: resolver.padding,
        headerHeight: resolver.headerHeight().ceilToDouble(),
        rowHeight: metrics.rowHeight.ceilToDouble(),
        viewportWidth: viewport,
        frozenLeading: resolver.reachableFrozen(frozenLeading),
      );
    } finally {
      resolver.dispose();
    }
  }
}

/// The working state of [AppTableLayout.resolve]: column widths and heading
/// layouts, narrowed step by step until the table fits [viewport] or can
/// narrow no further.
class _WidthResolver {
  _WidthResolver(this.metrics, this.viewport)
    : headings = List.filled(
        metrics.columns.length,
        AppHeadingLayout.horizontal,
      ),
      widths = _naturalWidths(metrics, _initialPadding),
      // Last, so that nothing after it can throw before resolve disposes it.
      _measurer = _TextMeasurer(metrics.direction, metrics.textScaler);

  final AppTableMetrics metrics;
  final double viewport;
  final _TextMeasurer _measurer;
  final List<AppHeadingLayout> headings;
  List<double> widths;
  double padding = _initialPadding;

  static const double _initialPadding = 12;

  List<AppColumn> get _columns => metrics.columns;
  TextStyle get _headingStyle => metrics.headingStyle;

  double get _total => widths.fold(0, (sum, value) => sum + value);
  bool get _overflows => _total > viewport;

  double _iconWidth(int i) => _sortIconWidth(_columns[i]);

  static double _sortIconWidth(AppColumn column) => column.sortable
      ? AppTableLayout.sortIconSize + AppTableLayout.sortGap
      : 0;

  double _longestWordWidth(int i) => _columns[i].label
      .split(RegExp(r'\s+'))
      .fold<double>(
        0,
        (width, word) =>
            math.max(width, _measurer.size(word, _headingStyle).width),
      );

  /// Each column as wide as its content or its heading, with [padding].
  static List<double> _naturalWidths(
    AppTableMetrics metrics,
    double padding,
  ) => [
    for (var i = 0; i < metrics.columns.length; i++)
      math.max(
            metrics.content[i],
            metrics.headingSizes[i].width + _sortIconWidth(metrics.columns[i]),
          ) +
          padding * 2,
  ];

  /// A column's width with its heading wrapped or on its side.
  double _compactWidth(int i) =>
      math.max(
        metrics.content[i],
        math.max(
          metrics.headingSizes[i].height,
          _columns[i].sortable ? AppTableLayout.sortIconSize : 0.0,
        ),
      ) +
      padding * 2;

  /// Tighter padding, if the natural widths do not fit.
  void fitPadding() {
    if (!_overflows) return;
    padding = 4;
    widths = _naturalWidths(metrics, padding);
  }

  /// Compact only as many headings as the width needs, the ones that give back
  /// the most first. Doing every one at once turned each into a narrow column
  /// and shrank the whole table to a strip, however much of the pane was
  /// spare, when a heading or two on its side would have been enough.
  void compactHeadings() {
    if (!_overflows) return;
    final options = [
      for (final members in _headingUnits()) ?_compacting(members),
    ]..sort((a, b) => b.saving.compareTo(a.saving));
    for (final option in options) {
      if (!_overflows) break;
      for (final i in option.members) {
        headings[i] = option.layout;
        widths[i] = math.min(widths[i], _compactWidth(i));
      }
    }
  }

  /// The columns whose headings change together: each column on its own,
  /// except that columns in a heading group go together, so related columns
  /// such as NRL and AFL always read alike.
  List<List<int>> _headingUnits() {
    final units = <List<int>>[];
    final byGroup = <String, List<int>>{};
    for (var i = 0; i < _columns.length; i++) {
      final group = _columns[i].headingGroup;
      if (group == null) {
        units.add([i]);
        continue;
      }
      byGroup
          .putIfAbsent(group, () {
            final created = <int>[];
            units.add(created);
            return created;
          })
          .add(i);
    }
    return units;
  }

  /// How [members] would compact and the width that would save, or null if
  /// they need not or cannot. A lone column is only worth changing if its
  /// heading does not fit. A group changes together, so any member's heading
  /// not fitting counts.
  ({List<int> members, AppHeadingLayout layout, double saving})? _compacting(
    List<int> members,
  ) {
    if (!members.any(_needsCompacting)) return null;
    final AppHeadingLayout layout;
    if (members.every(_canWrap)) {
      layout = AppHeadingLayout.wrapped;
    } else if (members.every((i) => _columns[i].numeric)) {
      layout = AppHeadingLayout.rotated;
    } else {
      return null;
    }
    final saving = members.fold<double>(
      0,
      (sum, i) => sum + math.max(0.0, widths[i] - _compactWidth(i)),
    );
    return (members: members, layout: layout, saving: saving);
  }

  bool _canWrap(int i) {
    final target = _compactWidth(i) - padding * 2;
    final wrapped = _measurer.size(
      _columns[i].label,
      _headingStyle,
      target - _iconWidth(i),
    );
    return wrapped.height <= metrics.headingSizes[i].height * 2 + 0.01 &&
        _longestWordWidth(i) <= target - _iconWidth(i) + 0.01;
  }

  bool _needsCompacting(int i) {
    final target = _compactWidth(i) - padding * 2;
    return target < metrics.headingSizes[i].width + _iconWidth(i);
  }

  /// Headings that are partly upright and partly on their side read as a
  /// mess. Once one has turned, every numeric heading turns too, so the
  /// figures read as one set, and each is narrower for it.
  void turnNumericHeadingsTogether() {
    if (!headings.contains(AppHeadingLayout.rotated)) return;
    for (var i = 0; i < _columns.length; i++) {
      if (!_columns[i].numeric) continue;
      headings[i] = AppHeadingLayout.rotated;
      widths[i] = math.min(widths[i], _compactWidth(i));
    }
  }

  /// Shorten the widest text columns, only after using compact headings.
  ///
  /// Spare width is left spare. Stretching the columns to consume it put acres
  /// of nothing between a name and its numbers, and on a desktop browser ran
  /// the table edge to edge. The table sizes to its content and the backdrop
  /// keeps the rest. The frozen half and the scrolling half are both read off
  /// these widths, so they agree exactly.
  void shortenTextColumns() {
    final textColumns = [
      for (var i = 0; i < _columns.length; i++)
        if (!_columns[i].numeric) i,
    ]..sort((a, b) => widths[b].compareTo(widths[a]));
    for (final i in textColumns) {
      if (!_overflows) break;
      final floor =
          math.max(metrics.minimum[i], _longestWordWidth(i) + _iconWidth(i)) +
          padding * 2;
      widths[i] -= math.min(math.max(0, widths[i] - floor), _total - viewport);
      if (widths[i] <
          metrics.headingSizes[i].width + _iconWidth(i) + padding * 2) {
        headings[i] = AppHeadingLayout.wrapped;
      }
    }
  }

  /// The heading row's height: the tallest heading, as laid out.
  double headerHeight() {
    var headerHeight = 48.0;
    for (var i = 0; i < _columns.length; i++) {
      final available = widths[i] - padding * 2 - _iconWidth(i);
      final height = headings[i] == AppHeadingLayout.rotated
          ? metrics.headingSizes[i].width + _iconWidth(i)
          : math.max(
              _measurer
                  .size(_columns[i].label, _headingStyle, available)
                  .height,
              _columns[i].sortable ? AppTableLayout.sortIconSize : 0,
            );
      headerHeight = math.max(headerHeight, height + 16);
    }
    return headerHeight;
  }

  /// [frozenLeading], less as many columns as keep some scrollable content
  /// reachable on extremely narrow panes.
  int reachableFrozen(int frozenLeading) {
    var frozen = frozenLeading;
    while (frozen > 0 &&
        _overflows &&
        widths.take(frozen).fold<double>(0, (sum, value) => sum + value) >
            viewport - 48) {
      frozen--;
    }
    return frozen;
  }

  void dispose() => _measurer.dispose();
}
