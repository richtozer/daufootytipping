import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// A tipper's picture, or their initials, which flies to the same picture on
/// the next page.
class TipperAvatar extends StatelessWidget {
  /// The picture of [tipperKey]'s tipper, [radius] across.
  const TipperAvatar({
    super.key,
    required this.tipperKey,
    required this.name,
    required this.photoUrl,
    required this.radius,
    this.round,
  });

  /// The tipper's database key, which tags the picture's flight. A tipper
  /// without one flies as the anonymous avatar.
  final String? tipperKey;

  /// The round the picture stands for, on pages that show a tipper once per
  /// round. It joins the tag, so each round's picture flies on its own.
  final int? round;

  /// The tipper's name, whose initials stand in for a missing picture.
  final String name;

  /// Where the tipper's picture is, if they have one.
  final String? photoUrl;

  /// The picture's radius.
  final double radius;

  @override
  Widget build(BuildContext context) {
    final shownRound = round;
    return Hero(
      tag: shownRound == null
          ? tipperKey ?? 'anonymous-avatar'
          : '$shownRound-$tipperKey',
      child: circleAvatarWithFallback(
        imageUrl: photoUrl,
        text: name,
        radius: radius,
      ),
    );
  }
}

Widget circleAvatarWithFallback({
  String? imageUrl,
  required String text,
  double radius = 35,
}) {
  String initials = '';
  text = sanitizeString(text);
  if (text.isNotEmpty) {
    List<String> nameParts = text.split(' ');

    if (nameParts.length > 1) {
      // If name is multiple words, use the first character of the first two words
      initials = nameParts
          .take(2)
          .map(
            (word) => word.characters.first,
          ) // Use characters.first for Unicode safety
          .join();
    } else {
      // If name is one word, use the first two grapheme clusters
      initials = text.characters
          .take(2)
          .toString(); // Take the first two grapheme clusters
    }
  }

  initials = initials.toUpperCase(); // Convert to uppercase
  final ImageProvider? foregroundImage = (imageUrl == null || imageUrl.isEmpty)
      ? null
      : CachedNetworkImageProvider(imageUrl);

  return CircleAvatar(
    radius: radius,
    foregroundImage: foregroundImage,
    onForegroundImageError: foregroundImage == null
        ? null
        : (error, stackTrace) {},
    child: Center(
      child: Text(
        initials,
        style: TextStyle(color: Colors.white, fontSize: radius == 40 ? 40 : 15),
      ),
    ),
  );
}

String sanitizeString(String input) {
  return String.fromCharCodes(input.codeUnits);
}
