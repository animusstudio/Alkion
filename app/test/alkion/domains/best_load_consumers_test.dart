import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:alkion/catalog_ui/catalog_scope.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/store/local_store.dart';
import 'package:alkion/store/schema.dart';
import 'package:alkion/session/session_manager.dart';
import 'package:alkion/settings/settings_service.dart';
import 'package:alkion/units/unit_service.dart';
import 'package:alkion/l10n/app_localizations.dart';
import 'package:alkion/theme/app_theme.dart';
import 'package:alkion/theme/tokens.dart';
import '../../support/app_fonts.dart';
import '../../support/memory_catalog_state.dart';
import '../workflows/compatibility_history_test.dart'
    show archiveOwned, checkpoint;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alkion/data/exercise_repository.dart';
import 'package:alkion/data/session_repository.dart';
import 'local_screen_harness.dart';

class ConsumerHarness {
  late Directory root;
  late AlkionProfile profile;
  late LocalStore database;
  late Zone owner;
  late UnitService units;
  late SettingsService settings;
  final manager = SessionManager();

  ConsumerHarness({this.withCatalog = false});

  /// Whether a memory catalog sits above the app: the Plan library is then
  /// the catalog browser, where a stored custom exercise opens its editor.
  final bool withCatalog;
  final catalog = MemoryCatalogState.synthetic();
  LocalDatabase get localDatabase => RealZoneDatabase(database, owner);

  /// Makes the stored exercise [id] a custom exercise named [name].
  void custom(String id, String name) =>
      catalog.exercises[id] = CatalogChoice.custom(name, 'load_reps');
  Future<void> open(
    WidgetTester tester, {
    required Future<void> Function(LocalStore) seed,
  }) async {
    await tester.runAsync(() async {
      owner = Zone.current;
      root = await Directory.systemTemp.createTemp(
        'alkion-workflow-best-load-',
      );
      profile = await AlkionProfile.open(
        supportRoot: Directory('${root.path}/dev.animusstudio.alkion.dev'),
      );
      database = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: prescriptionSchemaRegistry(),
      );
      await seed(database);
      units = UnitService.local(localDatabase);
      settings = SettingsService.local(localDatabase);
      await units.load();
      await settings.load();
      await initializeDateFormatting();
      await preloadAppFonts();
    });
  }

  Widget wrap(Widget home) {
    final app = MaterialApp(
      theme: buildTheme(Brightness.dark, accents[0]),
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );
    return MultiProvider(
      providers: [
        Provider<LocalDatabase>.value(value: localDatabase),
        Provider<DomainRecovery>.value(value: DomainRecovery(database.recover)),
        ChangeNotifierProvider<UnitService>.value(value: units),
        ChangeNotifierProvider<SettingsService>.value(value: settings),
        ChangeNotifierProvider<SessionManager>.value(value: manager),
      ],
      child: withCatalog ? CatalogScope(state: catalog, child: app) : app,
    );
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settleReal(tester, ticks: 3);
  }

  Future<void> reopen(WidgetTester tester, int index) async {
    await unmount(tester);
    await tester.runAsync(() async {
      final before = await database.inventory();
      await checkpoint(database, root, 'before-reopen-$index');
      await database.close();
      database = await LocalStore.open(
        profile: profile,
        expectedProfileId: profile.profileId,
        schema: prescriptionSchemaRegistry(),
      );
      expect(await database.inventory(), before);
      units = UnitService.local(localDatabase);
      settings = SettingsService.local(localDatabase);
      await units.load();
      await settings.load();
      await checkpoint(database, root, 'after-reopen-$index');
    });
  }

  Future<void> close(WidgetTester tester) => tester.runAsync(() async {
    catalog.dispose();
    await checkpoint(database, root, 'final');
    await database.close();
    await archiveOwned(root);
  });
}

Future<void> editLoad(
  LocalDatabase db,
  String workout,
  String set,
  String value,
) async {
  final parent = await db.get(
    'SELECT revision FROM sessions WHERE profile_id=? AND id=?',
    [db.profileId, workout],
  );
  final row = await db.get(
    'SELECT revision FROM sets WHERE profile_id=? AND id=?',
    [db.profileId, set],
  );
  final repo = SessionRepository.local(db);
  await repo.commitPrepared(
    repo.prepareHistoryEdit(workout, parent['revision'] as int, {
      'mode': 'edit',
      'set': {
        'id': set,
        'base': row['revision'],
        'fields': {'weight_kg': value},
      },
    }),
  );
}

Future<void> visibility(
  LocalDatabase db,
  String workout, {
  required bool restore,
}) async {
  final parent = await db.get(
    'SELECT revision FROM sessions WHERE profile_id=? AND id=?',
    [db.profileId, workout],
  );
  final repo = SessionRepository.local(db);
  await repo.commitPrepared(
    repo.prepareDelete(workout, parent['revision'] as int, restore: restore),
  );
}

Uint8List importedBytes({bool includeOverflow = false}) {
  final loads = <String, Object?>{
    'imported': '60.0000',
    'unknown': '9999oops',
    'empty': '',
    'null': null,
    'exponent': '1e3',
    if (includeOverflow) 'overflow': List.filled(400, '9').join(),
    'missing': null,
    'negative': '-5.2500',
    'zero': '0.0000',
  };
  return Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        'format': 'reps-export',
        'version': 1,
        'kind': 'full',
        'settings': <String, Object?>{},
        'data': {
          'exercises': [
            for (final id in loads.keys)
              {
                'id': id,
                'name': 'Imported $id',
                'slug': id,
                'muscle_group': 'chest',
                'compound': 0,
                'plate_step_kg': '2.50',
                'is_template': 0,
              },
          ],
          'day_templates': [],
          'day_template_items': [],
          'sessions': [
            {
              'id': 'old',
              'date': '2026-10-16',
              'created_at': '2026-10-16T09:00:00Z',
            },
          ],
          'sets': [
            for (final entry in loads.entries)
              {
                'id': entry.key,
                'session_id': 'old',
                'exercise_id': entry.key,
                'set_number': loads.keys.toList().indexOf(entry.key) + 1,
                if (entry.key != 'missing') 'weight_kg': entry.value,
                'reps': 5,
                'rir': 9,
                'is_warmup': 0,
                'is_top_set': 1,
                'is_pr': 1,
              },
            {
              'id': 'higher',
              'session_id': 'old',
              'exercise_id': 'imported',
              'set_number': 9,
              'weight_kg': '100.0000',
              'reps': 5,
              'rir': null,
              'is_warmup': 0,
              'is_top_set': 0,
              'is_pr': 0,
            },
            {
              'id': 'warm',
              'session_id': 'old',
              'exercise_id': 'imported',
              'set_number': 10,
              'weight_kg': '9999.00',
              'reps': 5,
              'rir': null,
              'is_warmup': 1,
              'is_top_set': 1,
              'is_pr': 1,
            },
          ],
          'bodyweight_logs': [],
          'muscle_targets': [],
        },
      }),
    ),
  );
}

// The shared harness and seeds above serve other workflow tests. The
// best-load consumer test that lived here read the retired pre-catalog
// best-load rows and was removed with them.
void main() {}
