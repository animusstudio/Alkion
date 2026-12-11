import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../catalog/catalog_artwork.dart';
import '../settings/settings_service.dart';

/// The artwork edition the body style setting chooses: female art for the
/// female body style, else the default edition. Watches the setting, so a
/// change redraws every thumbnail. Without settings it is the default.
CatalogArtworkEdition watchArtworkEdition(BuildContext context) =>
    context.watch<SettingsService?>()?.bodyStyle == 'female'
    ? CatalogArtworkEdition.female
    : CatalogArtworkEdition.male;
