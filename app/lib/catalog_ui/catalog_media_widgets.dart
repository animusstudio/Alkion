import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/alkion_icon.dart';
import '../catalog/catalog_artwork.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/exercise_look.dart';
import '../theme/typography.dart';
import '../widgets/glyph_loading.dart';
import 'exercise_film.dart';

/// Decorative: the selection row already speaks the full exercise identity.
/// Shows the person, not the whole machine, and a little brighter: the still
/// is small here.
class CatalogArtworkThumbnail extends StatelessWidget {
  const CatalogArtworkThumbnail({
    super.key,
    required this.artwork,
    this.width = 52,
    this.height = 56,
  });

  final CatalogExerciseArtwork artwork;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: _ArtworkFrame(
          asset: artwork.still,
          width: width,
          part: artworkPart(artwork, Size(width, height)),
          tone: (pattern: width > 90 ? .55 : .35, lift: 1.35, sharpen: 0),
          shape: GlyphRevealShape.none,
        ),
      ),
    ),
  );
}

/// The whole still, in shares of it.
const _whole = Rect.fromLTWH(0, 0, 1, 1);

/// The part of the still that a thumbnail of the size [frame] shows, in
/// shares of the still: the person with a margin, or the whole still where
/// that shows the person larger. It has the shape of [frame], so it may reach
/// over the still's edge.
Rect artworkPart(CatalogExerciseArtwork artwork, Size frame) {
  final person = Rect.fromLTRB(
    artwork.personLeft,
    artwork.personTop,
    artwork.personRight,
    artwork.personBottom,
  );
  final whole = _shaped(_whole, frame.aspectRatio);
  final cut = _shaped(
    person.inflate(.06 * person.longestSide),
    frame.aspectRatio,
  );
  if (cut.width >= whole.width) return whole;
  // Inside the still where it fits, else centred on it.
  double start(double at, double length) =>
      length >= 1 ? .5 - length / 2 : at.clamp(0, 1 - length);
  return Rect.fromLTWH(
    start(cut.left, cut.width),
    start(cut.top, cut.height),
    cut.width,
    cut.height,
  );
}

/// [rect] made wider or higher to the [aspect] ratio, around its centre.
Rect _shaped(Rect rect, double aspect) => Rect.fromCenter(
  center: rect.center,
  width: math.max(rect.width, rect.height * aspect),
  height: math.max(rect.height, rect.width / aspect),
);

/// The decode width of a still of which the share [part] is shown [width] dp
/// wide: one pixel of the picture for one of the screen, but never more than
/// the files have.
int artworkDecodeWidth(double width, double part, double devicePixelRatio) =>
    (width * devicePixelRatio / part).ceil().clamp(1, 960);

/// The whole still, square and as wide as the page, but at most [maxHeight]
/// high; then it stands in the middle of a black band. The film plays in its
/// place.
class CatalogArtworkDetails extends StatelessWidget {
  const CatalogArtworkDetails({
    super.key,
    required this.artwork,
    required this.maxHeight,
  });

  final CatalogExerciseArtwork artwork;
  final double maxHeight;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = math.min(constraints.maxWidth, maxHeight);
          return Center(
            heightFactor: 1,
            child: SizedBox.square(
              dimension: side,
              child: ExerciseFilm(
                key: ValueKey(artwork.film),
                asset: artwork.film,
                plain: _still(context, artwork.still, side, _whole),
                tone: _pageTone,
                still: _ArtworkFrame(
                  asset: artwork.still,
                  width: side,
                  part: _whole,
                  tone: _pageTone,
                  shape: GlyphRevealShape.wave,
                  showErrorLabel: true,
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

const ExerciseTone _pageTone = (pattern: .7, lift: 1, sharpen: .4);

/// The file of a still, decoded for the share [part] of it at [width] dp.
ImageProvider _still(
  BuildContext context,
  String asset,
  double width,
  Rect part,
) {
  final pixels = artworkDecodeWidth(
    width,
    part.width,
    MediaQuery.devicePixelRatioOf(context),
  );
  return ResizeImage(
    AssetImage(asset),
    width: pixels,
    height: pixels,
    policy: ResizeImagePolicy.fit,
  );
}

/// A decoding image goes through the shared [GlyphReveal]: a decode within
/// the grace shows the image at once; a longer one shows a static glyph box
/// in its own rectangle, which a large image dissolves from with the
/// centre-out wave and a thumbnail ([GlyphRevealShape.none]) simply
/// replaces. A cached (synchronous) image shows at once; a failed one goes
/// straight to the caller's error builder.
Widget _decoding(
  Widget image, {
  required bool loading,
  required bool sync,
  required GlyphRevealShape shape,
  required Color cover,
  Color? ink,
  Color? highlight,
}) => sync
    ? image
    : GlyphReveal(
        loading: loading,
        shape: shape,
        cover: cover,
        highlight: highlight,
        // Decodes are short: a static field, no sweep loop per thumbnail.
        skeleton: GlyphSkeleton.box(
          key: const Key('catalog-artwork-loading'),
          active: false,
          ink: ink,
          highlight: highlight,
        ),
        child: image,
      );

class _ArtworkFrame extends StatelessWidget {
  const _ArtworkFrame({
    required this.asset,
    required this.width,
    required this.part,
    required this.tone,
    required this.shape,
    this.showErrorLabel = false,
  });

  final String asset;
  final double width;

  /// The part of the still to show, in shares of it.
  final Rect part;
  final ExerciseTone tone;

  /// How the image appears after a decode that outlasts the grace.
  final GlyphRevealShape shape;
  final bool showErrorLabel;

  @override
  Widget build(BuildContext context) {
    // The frame is black in both themes, so the worked muscle takes the plain
    // accent in both.
    final accent = context.tokens.accent;
    final still = _still(context, asset, width, part);
    return ColoredBox(
      color: Colors.black,
      child: ValueListenableBuilder(
        valueListenable: ExerciseLook.loading,
        builder: (context, lookLoading, _) => Image(
          image: still,
          fit: BoxFit.contain,
          excludeFromSemantics: true,
          frameBuilder: (context, child, frame, sync) => _decoding(
            // Without semantics the child is the bare picture. Anything else
            // is shown as it is.
            child is RawImage
                ? ExercisePicture(
                    image: child.image,
                    part: part,
                    tone: tone,
                    accent: accent,
                  )
                : child,
            loading: frame == null || lookLoading,
            sync: sync && !lookLoading,
            shape: shape,
            cover: Colors.black,
            ink: Colors.white70,
            highlight: Colors.white,
          ),
          errorBuilder: (context, error, stack) => Center(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: showErrorLabel
                  ? Text(
                      AppLocalizations.of(context).catalogMediaUnavailable,
                      textAlign: TextAlign.center,
                      style: WorkoutType.body(size: 14, color: Colors.white70),
                    )
                  : const AlkionIcon(
                      AlkionGlyph.imageUnavailable,
                      color: Colors.white70,
                      size: 20,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
