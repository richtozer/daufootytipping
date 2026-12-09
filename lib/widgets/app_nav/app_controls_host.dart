import 'dart:math' as math;

import 'package:daufootytipping/view_models/app_controls_viewmodel.dart';
import 'package:daufootytipping/widgets/app_nav/app_controls_observer.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_button.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_pill.dart';
import 'package:daufootytipping/widgets/app_nav/app_glass_style.dart';
import 'package:daufootytipping/widgets/app_nav/app_nav_placement.dart';
import 'package:flutter/material.dart';

/// Names the Back control for screen readers and the long-press tooltip.
const String kBackActionLabel = 'Back';

/// Gap between the controls and the edge of the display, or of its inset.
const double kControlsEdgeMargin = 12;

/// How close Back and the page actions sit to the display edge in an inset too
/// slim to centre them in: just inside the edge, over the inset.
const double kControlsInsetEdgeMargin = 4;

/// The gap kept between the side controls and the content beside them.
const double kControlsContentGap = 8;

const Duration _morphDuration = Duration(milliseconds: 260);

/// How long the controls take to fade out of the way, and back.
const Duration _fadeDuration = Duration(milliseconds: 220);

/// Floats the app's navigation controls over the Navigator. The tab pill is
/// centred along the bottom of a tall display; Back and page actions stay in
/// the bottom-right corner. On a short wide display everything runs down the
/// right edge.
///
/// Hosted once above the Navigator so the tab pill can morph into Back as a
/// page is pushed and back again as it is popped, rather than each page
/// drawing its own. The controls run along the bottom or down the right edge
/// as [appNavPlacement] decides, and the content is told how much room they
/// take so nothing sits under them.
class AppControlsHost extends StatelessWidget {
  const AppControlsHost({
    super.key,
    required this.viewModel,
    required this.observer,
    required this.child,
    this.notice,
  });

  final AppControlsViewModel viewModel;
  final AppControlsObserver observer;

  /// The Navigator.
  final Widget child;

  /// A transient notice, such as a lost connection, floated just clear of the
  /// controls and the content's reserved edge. It sizes itself, and builds an
  /// empty box when there is nothing to say.
  final Widget? notice;

  @override
  Widget build(BuildContext context) {
    final notice = this.notice;
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final media = MediaQuery.of(context);
        final layout = _HostLayout.of(media, viewModel);
        return Stack(
          children: [
            Positioned.fill(
              child: MediaQuery(
                data: media.copyWith(padding: layout.contentPadding),
                child: child,
              ),
            ),
            Positioned(
              left: layout.left,
              right: layout.right,
              bottom: layout.bottom,
              child: _Controls(
                viewModel: viewModel,
                observer: observer,
                axis: layout.axis,
                mode: layout.controlsMode,
                alignment: layout.alignment,
                faded: layout.faded,
              ),
            ),
            if (notice != null)
              Positioned(
                left: media.padding.left + kControlsEdgeMargin,
                right: layout.contentPadding.right + kControlsEdgeMargin,
                bottom:
                    math.max(
                      layout.contentPadding.bottom,
                      media.viewInsets.bottom,
                    ) +
                    kControlsContentGap,
                child: notice,
              ),
          ],
        );
      },
    );
  }
}

/// Where the controls go and the room the content leaves for them, for one
/// display and one state of the controls.
class _HostLayout {
  const _HostLayout._({
    required this.axis,
    required this.controlsMode,
    required this.contentPadding,
    required this.left,
    required this.right,
    required this.bottom,
    required this.alignment,
    required this.faded,
  });

  factory _HostLayout.of(MediaQueryData media, AppControlsViewModel viewModel) {
    final placement = appNavPlacement(
      size: media.size,
      displayPadding: media.padding,
    );
    final axis = placement == AppNavPlacement.bottom
        ? Axis.horizontal
        : Axis.vertical;
    final mode = viewModel.mode;
    final keyboardUp = media.viewInsets.bottom > 0;
    final overlayOnTop = viewModel.overlayOnTop;
    // A page with actions of its own, such as Save on a form, keeps them in
    // reach above the keyboard. Otherwise the controls step aside for it.
    final aboveKeyboard =
        keyboardUp &&
        !overlayOnTop &&
        mode == AppControlsMode.back &&
        viewModel.pageActions.isNotEmpty;
    // A dialog or sheet covers the page, so the controls step aside for it
    // too, while the content keeps their room so nothing moves behind it.
    final hidden = overlayOnTop || (keyboardUp && !aboveKeyboard);
    // Only Back on its own is short enough to tuck into a slim inset.
    final tucksIntoInset =
        mode == AppControlsMode.back && viewModel.pageActions.isEmpty;
    final horizontal = axis == Axis.horizontal;
    final padding = media.padding;
    return _HostLayout._(
      axis: axis,
      controlsMode: hidden ? AppControlsMode.none : mode,
      contentPadding: _contentPadding(
        padding,
        media.size,
        axis,
        mode,
        tucksIntoInset,
      ),
      // Along the bottom the tab pill is centred between the side insets; Back
      // and the page's actions stay in the right-hand corner. Down the side
      // everything hugs the right edge, where the thumb is.
      left: horizontal ? padding.left + kControlsEdgeMargin : null,
      right: horizontal
          ? padding.right + kControlsEdgeMargin
          : _rightOffset(padding, tucksIntoInset),
      bottom: aboveKeyboard
          ? media.viewInsets.bottom + kControlsEdgeMargin
          : _bottomOffset(padding, media.size, axis),
      alignment: horizontal && mode == AppControlsMode.tabs
          ? Alignment.bottomCenter
          : Alignment.bottomRight,
      // Only along the bottom, where the content runs under them.
      faded: horizontal && viewModel.controlsFaded,
    );
  }

  /// Along the bottom, or down the right edge.
  final Axis axis;

  /// What the controls show: none while they step aside.
  final AppControlsMode controlsMode;

  /// The room the content must leave so the controls never cover it.
  final EdgeInsets contentPadding;

  /// The controls' offsets from the display's edges.
  final double? left;
  final double right;
  final double bottom;

  /// Where the controls sit in the room they are given.
  final Alignment alignment;

  /// Whether the controls fade out of the way.
  final bool faded;

  /// The room the content must leave so the controls never cover it.
  static EdgeInsets _contentPadding(
    EdgeInsets padding,
    Size size,
    Axis axis,
    AppControlsMode mode,
    bool tucksIntoInset,
  ) {
    if (mode == AppControlsMode.none) {
      return padding;
    }
    if (axis == Axis.horizontal) {
      return padding.copyWith(
        bottom:
            _bottomOffset(padding, size, axis) +
            kGlassHorizontalThickness +
            kControlsEdgeMargin,
      );
    }
    // From the same offset the controls are placed at, so the room reserved is
    // exactly the room they take whatever the inset is.
    final sideRoom =
        _rightOffset(padding, tucksIntoInset) +
        kGlassSideThickness +
        kControlsContentGap;
    return padding.copyWith(
      right: padding.right > sideRoom ? padding.right : sideRoom,
    );
  }

  /// Clear of the home indicator where there is one, and of a corner camera
  /// when the controls run down the side.
  static double _bottomOffset(EdgeInsets padding, Size size, Axis axis) {
    final clearOfIndicator = padding.bottom > 0
        ? padding.bottom + 4
        : kControlsEdgeMargin;
    if (axis == Axis.horizontal) {
      return clearOfIndicator;
    }
    return math.max(clearOfIndicator, sideControlsBottomClearance(size: size));
  }

  /// Where the controls sit from the right edge. Centred in an inset wide
  /// enough to hold them, so they take room the content could not use anyway.
  /// In a slimmer inset the tall tab pill sits clear of it, in the content's
  /// area, which is told to leave room for it: in landscape the inset can hold
  /// a Dynamic Island, and the pill is tall enough to reach it. So is a column
  /// of page actions above Back. Back on its own is short, so it tucks just
  /// inside the display edge, over the inset, as there is nothing in it for it
  /// to cover. With no inset the controls float clear of the edge.
  static double _rightOffset(EdgeInsets padding, bool tucksIntoInset) {
    if (padding.right >= kSideControlsInsetWidth) {
      return (padding.right - kGlassSideThickness) / 2;
    }
    if (padding.right <= 0) {
      return kControlsEdgeMargin;
    }
    return tucksIntoInset
        ? kControlsInsetEdgeMargin
        : padding.right + kControlsEdgeMargin;
  }
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.viewModel,
    required this.observer,
    required this.axis,
    required this.mode,
    required this.alignment,
    required this.faded,
  });

  final AppControlsViewModel viewModel;
  final AppControlsObserver observer;
  final Axis axis;
  final AppControlsMode mode;

  /// Where the controls sit in the room the host gives them. The tab pill is
  /// centred along the bottom and everything else is in the right-hand corner,
  /// so the controls slide across as the pill becomes Back.
  final Alignment alignment;

  /// Fading out, out of the way of the last rows of a long table.
  final bool faded;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: faded,
      child: ExcludeSemantics(
        excluding: faded,
        child: AnimatedOpacity(
          opacity: faded ? 0 : 1,
          duration: _fadeDuration,
          curve: Curves.easeInOut,
          child: AnimatedAlign(
            alignment: alignment,
            duration: _morphDuration,
            curve: Curves.easeOutCubic,
            child: AnimatedSize(
              duration: _morphDuration,
              curve: Curves.easeOutCubic,
              alignment: alignment,
              child: AnimatedSwitcher(
                duration: _morphDuration,
                layoutBuilder: (current, previous) => Stack(
                  alignment: alignment,
                  children: [...previous, ?current],
                ),
                child: _ControlsContent(
                  kind: _ControlsContent.kindFor(mode, viewModel),
                  viewModel: viewModel,
                  observer: observer,
                  axis: axis,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the controls show, which the switcher cross-fades between.
enum _ControlsContentKind { none, tabs, back, backGroup }

/// The tab pill, Back alone, or the page's actions with Back.
class _ControlsContent extends StatelessWidget {
  _ControlsContent({
    required this.kind,
    required this.viewModel,
    required this.observer,
    required this.axis,
  }) : super(key: ValueKey(kind));

  /// What the controls show for [mode]: none where no screen owns the tabs.
  static _ControlsContentKind kindFor(
    AppControlsMode mode,
    AppControlsViewModel viewModel,
  ) => switch (mode) {
    AppControlsMode.none => _ControlsContentKind.none,
    AppControlsMode.tabs =>
      viewModel.tabs == null
          ? _ControlsContentKind.none
          : _ControlsContentKind.tabs,
    AppControlsMode.back =>
      viewModel.pageActions.isEmpty
          ? _ControlsContentKind.back
          : _ControlsContentKind.backGroup,
  };

  final _ControlsContentKind kind;
  final AppControlsViewModel viewModel;
  final AppControlsObserver observer;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final tabs = viewModel.tabs;
    final back = AppGlassAction(
      icon: Icons.arrow_back,
      label: kBackActionLabel,
      onPressed: viewModel.backHeld ? null : observer.goBack,
    );
    return switch (kind) {
      _ControlsContentKind.tabs when tabs != null => AppGlassPill(
        destinations: tabs.destinations,
        selectedIndex: tabs.selectedIndex,
        onSelected: tabs.onSelected,
        axis: axis,
      ),
      // The kind is tabs only while there are tabs.
      _ControlsContentKind.none ||
      _ControlsContentKind.tabs => const SizedBox.shrink(),
      _ControlsContentKind.back => AppGlassButton(
        action: back,
        size: axis == Axis.horizontal
            ? kGlassHorizontalThickness
            : kGlassSideThickness,
      ),
      _ControlsContentKind.backGroup => AppGlassGroup(
        actions: [...viewModel.pageActions, back],
        axis: axis,
      ),
    };
  }
}
