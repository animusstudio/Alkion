import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../catalog/catalog_artwork.dart';
import '../settings/settings_service.dart';

/// The artwork edition the body style setting chooses: female art for the
/// female body style, else the default edition. Depends on the body style
/// alone, so only a body style change (not any other setting) redraws a
/// thumbnail. Without settings it is the default.
CatalogArtworkEdition watchArtworkEdition(BuildContext context) =>
    context.select<SettingsService?, String?>((s) => s?.bodyStyle) == 'female'
    ? CatalogArtworkEdition.female
    : CatalogArtworkEdition.male;
