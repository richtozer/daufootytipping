import 'package:daufootytipping/pages/user_home/user_home_tips_geometry.dart';
import 'package:daufootytipping/theme_data.dart';
import 'package:daufootytipping/view_models/daucomps_viewmodel.dart';
import 'package:daufootytipping/widgets/app_icon.dart';
import 'package:flutter/material.dart';

/// The last card of the list.
///
/// Taller by the room the floating controls take along the bottom, so the card
/// can scroll clear of them. Its content stays where it was, at the top, and the
/// extra is simply card below it.
class EndFooter extends StatelessWidget {
  const EndFooter({super.key});

  static const double height = kTipsEndFooterHeight;

  /// The footer's height here, the room for the floating controls included.
  static double extentIn(BuildContext context) =>
      height + MediaQuery.paddingOf(context).bottom;

  @override
  Widget build(BuildContext context) {
    final controlsRoom = MediaQuery.paddingOf(context).bottom;
    return SizedBox(
      height: extentIn(context),
      child: _CompBoundaryCard(
        iconSize: 46,
        title: 'End of regular competition',
        body: 'Hope to see you again next year.',
        bottomRoom: controlsRoom,
      ),
    );
  }
}

class WelcomeHeader extends StatelessWidget {
  const WelcomeHeader({required this.daucompsViewmodelConsumer, super.key});

  final DAUCompsViewModel daucompsViewmodelConsumer;

  static const double height = kTipsWelcomeHeaderHeight;

  @override
  Widget build(BuildContext context) {
    return _CompBoundaryCard(
      iconSize: 64,
      title:
          'Start of competition\n${daucompsViewmodelConsumer.selectedDAUComp?.name ?? ''}',
      body: 'New here? You will find instructions and scoring information in the [Help...] section on the Profile Tab.',
    );
  }
}

class _CompBoundaryCard extends StatelessWidget {
  const _CompBoundaryCard({
    required this.iconSize,
    required this.title,
    this.body,
    this.bottomRoom = 0,
  });

  final double iconSize;
  final String title;
  final String? body;

  /// Extra card kept empty below the content.
  final double bottomRoom;

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardCornerRadius),
      ),
      color: Colors.black38,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18.0, 10.0, 18.0, 10.0 + bottomRoom),
        child: Row(
          children: [
            SizedBox(
              width: iconSize + 8,
              child: Center(child: AppIcon(size: iconSize, borderRadius: 12)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: body == null
                  ? Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 18,
                      ),
                      textAlign: TextAlign.center,
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 16,
                            height: 1.1,
                          ),
                          softWrap: true,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Flexible(
                          child: Text(
                            body!,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 14,
                              height: 1.15,
                            ),
                            softWrap: true,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
