import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/alkion_icon.dart';
import '../theme/app_theme.dart';
import '../theme/typography.dart';
import 'profile_rows.dart';

/// The public source of the app, as the AGPL asks for.
const String alkionSourceAddress = 'github.com/animusstudio/Alkion';

/// The credit the BodyParts3D licence asks for, in its own words.
const String bodyParts3dCredit =
    'BodyParts3D, © The Database Center for Life Science licensed under CC '
    'Attribution 4.0 International';

const String _ccBySa = 'assets/catalog/LICENSE.txt';

/// Who made what the app is built from, and under which license. One row per
/// part; a tap opens its full notice, which ships with the app. Credits are
/// names and license terms, so they are not translated.
class AlkionLicensesPage extends StatelessWidget {
  const AlkionLicensesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _Page(
      title: l.licensesTitle,
      child: ListView(
        padding: EdgeInsets.only(bottom: _bottomInset(context)),
        children: [
          _CreditRow(
            title: 'Alkion',
            credit:
                '© 2026 psychonaut0. AGPL-3.0-only, earlier parts MIT. '
                'Source code: $alkionSourceAddress',
            onTap: () => _read(context, 'Alkion', const [
              'assets/licenses/NOTICE.md',
              'assets/licenses/AGPL-3.0.txt',
              'assets/licenses/MIT-legacy.txt',
            ]),
          ),
          _CreditRow(
            key: const Key('licenses-body'),
            title: l.licensesBody,
            credit:
                'psychonaut0, CC BY-SA 4.0. Muscles from $bodyParts3dCredit. '
                'Body shape from a scan by Statens Museum for Kunst and base '
                'mesh from MakeHuman, both CC0.',
            onTap: () => _read(context, l.licensesBody, const [
              'android/app/src/main/assets/body_models/NOTICE.md',
              _ccBySa,
            ]),
          ),
          _CreditRow(
            key: const Key('licenses-artwork'),
            title: l.licensesArtwork,
            credit:
                'psychonaut0 (2026), CC BY-NC-ND 4.0. '
                'Muscles from $bodyParts3dCredit.',
            onTap: () => _read(context, l.licensesArtwork, const [
              'assets/exercise_media/NOTICE.md',
              'assets/licenses/CC-BY-NC-ND-4.0.txt',
            ]),
          ),
          _CreditRow(
            title: l.licensesCatalog,
            credit: 'psychonaut0 (2026), CC BY-SA 4.0. Unmodified.',
            onTap: () => _read(context, l.licensesCatalog, const [
              'assets/catalog/NOTICE.md',
              _ccBySa,
            ]),
          ),
          _CreditRow(
            title: l.licensesIcons,
            credit:
                'Iconoir, © 2021 Luca Burgio, MIT. Changed line widths. '
                'Alkion outlines: © 2026 Animus Studio, AGPL-3.0-only.',
            onTap: () =>
                _read(context, l.licensesIcons, const ['assets/icons/NOTICE']),
          ),
          _CreditRow(
            title: l.licensesBackground,
            credit:
                'With code from webgl-noise, © 2011 Ashima Arts, '
                '©\u00a02011-2016 Stefan Gustavson, MIT.',
            onTap: () => _read(context, l.licensesBackground, const [
              'assets/licenses/webgl-noise.txt',
            ]),
          ),
          _CreditRow(
            title: l.licensesFonts,
            credit:
                'Space Grotesk, Hanken Grotesk, JetBrains Mono, Space Mono. '
                'SIL Open Font License 1.1.',
            onTap: () => _read(context, l.licensesFonts, const [
              'assets/google_fonts/OFL.txt',
              'assets/google_fonts/SpaceMono-OFL.txt',
            ]),
          ),
          // Each list names what the app of that system contains.
          if (defaultTargetPlatform == TargetPlatform.android)
            _CreditRow(
              title: l.licensesAndroid,
              credit:
                  'Android Jetpack, Kotlin, Tink, Gson, Okio and others. '
                  'Apache 2.0, BSD 3-Clause, GPL 2 with Classpath Exception.',
              onTap: () => _read(context, l.licensesAndroid, const [
                'assets/licenses/android-libraries.md',
                'assets/licenses/Apache-2.0.txt',
                'assets/licenses/GPL-2.0-Classpath.txt',
              ]),
            ),
          if (defaultTargetPlatform == TargetPlatform.iOS)
            _CreditRow(
              title: l.licensesIos,
              credit: 'Rust, lru. Apache 2.0, MIT.',
              onTap: () => _read(context, l.licensesIos, const [
                'assets/licenses/ios-libraries.md',
                'assets/licenses/Apache-2.0.txt',
              ]),
            ),
          _CreditRow(
            title: l.licensesPackages,
            credit: 'Flutter, Dart',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LicensePage(applicationName: 'Alkion'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _read(BuildContext context, String title, List<String> assets) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LicenseTextPage(title: title, assets: assets),
      ),
    );
  }
}

/// The full text of the notices in [assets], one after the other.
class LicenseTextPage extends StatefulWidget {
  const LicenseTextPage({super.key, required this.title, required this.assets});

  final String title;
  final List<String> assets;

  @override
  State<LicenseTextPage> createState() => _LicenseTextPageState();
}

class _LicenseTextPageState extends State<LicenseTextPage> {
  List<String>? _paragraphs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_paragraphs == null) _load(DefaultAssetBundle.of(context));
  }

  Future<void> _load(AssetBundle bundle) async {
    final texts = [
      for (final asset in widget.assets)
        await bundle.loadString(asset, cache: false),
    ];
    if (!mounted) return;
    setState(() => _paragraphs = texts.expand(licenseParagraphs).toList());
  }

  @override
  Widget build(BuildContext context) {
    final paragraphs = _paragraphs ?? const <String>[];
    final style = WorkoutType.body(size: 13, color: context.tokens.dim);
    return _Page(
      title: widget.title,
      child: SelectionArea(
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(
            profileInset,
            8,
            profileInset,
            _bottomInset(context),
          ),
          itemCount: paragraphs.length,
          itemBuilder: (context, i) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(paragraphs[i], style: style),
          ),
        ),
      ),
    );
  }
}

/// [text] as paragraphs that wrap to the screen: its fixed line breaks are
/// joined, except before a list item or a table row. Drops Markdown's marks
/// and rules, never a word.
List<String> licenseParagraphs(String text) {
  final paragraphs = <String>[];
  for (final block in text.split(RegExp(r'\n\s*\n'))) {
    final out = StringBuffer();
    for (final raw in block.split('\n')) {
      final line = raw
          .trim()
          .replaceFirst(RegExp(r'^(#+|>)\s*'), '')
          .replaceAll(RegExp(r'\*\*|`'), '');
      if (RegExp(r'^[-=|:\s]*$').hasMatch(line)) continue;
      final starts = RegExp(r'^([-*•|]|\([a-z0-9]+\)\s)').hasMatch(line);
      if (out.isNotEmpty) out.write(starts ? '\n' : ' ');
      out.write(
        line.startsWith('|')
            ? line
                  .split('|')
                  .map((cell) => cell.trim())
                  .where((cell) => cell.isNotEmpty)
                  .join(' · ')
            : line,
      );
    }
    if (out.isNotEmpty) paragraphs.add(out.toString());
  }
  return paragraphs;
}

double _bottomInset(BuildContext context) =>
    32 + MediaQuery.paddingOf(context).bottom;

/// A title over the content, on the app's plain background.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Scaffold(
      backgroundColor: tokens.bg,
      appBar: AppBar(
        backgroundColor: tokens.bg,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        title: Text(
          title,
          style: WorkoutType.body(
            size: 17,
            weight: FontWeight.w500,
            color: tokens.text,
          ),
        ),
      ),
      body: child,
    );
  }
}

/// A part of the app over its credit. Unlike a [ProfileRow], the credit is
/// never shortened: a license asks for all of it.
class _CreditRow extends StatelessWidget {
  const _CreditRow({
    super.key,
    required this.title,
    required this.credit,
    required this.onTap,
  });

  final String title;
  final String credit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MergeSemantics(
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: profileInset,
                vertical: 12,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: profileRowTitleStyle(context)),
                        const SizedBox(height: 3),
                        Text(credit, style: profileRowSubStyle(context)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AlkionIcon(
                    AlkionGlyph.chevronRight,
                    size: 16,
                    color: context.tokens.faint,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const ProfileHairline(),
    ],
  );
}
