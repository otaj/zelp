import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zelp/domain/output/existing_download.dart';
import 'package:zelp/domain/output/output_folder.dart';
import 'package:zelp/domain/store/store_item.dart';
import 'package:zelp/models/watch_model.dart';
import 'package:zelp/screens/store_catalog_screen.dart';
import 'package:zelp/screens/store_item_detail_screen.dart';
import 'package:zelp/screens/widgets/restorable_scroll_body.dart';
import 'package:zelp/screens/widgets/store_catalog/store_item_tile.dart';
import 'package:zelp/services/device_catalog.dart';
import 'package:zelp/services/device_usage_store.dart';
import 'package:zelp/services/download_storage.dart';
import 'package:zelp/services/store_browse_prefs.dart';
import 'package:zelp/services/store_catalog_service.dart';

import '../services/store_catalog_test_db.dart';

/// Regression: opening an item's detail page and returning must not reset the
/// catalog scroll position to the top.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late StoreCatalogService catalogService;

  final WatchModel seedWatch = WatchModel(
    deviceId: 'gtr4',
    name: 'GTR 4',
    osVersion: '3.0',
    variants: <WatchVariant>[
      WatchVariant(
        deviceSource: 229,
        productionId: 1,
        appName: 'com.huami.midong',
      ),
    ],
  );

  List<StoreItem> seedItems(int count) => <StoreItem>[
    for (int i = 0; i < count; i++)
      StoreItem(
        appId: 1000 + i,
        entryType: StoreEntryType.lightapp,
        deviceId: 'gtr4',
        deviceSource: 229,
        version: '1.0.$i',
        name: 'App ${i.toString().padLeft(2, '0')}',
        brief: 'Brief $i',
        description: 'Description $i',
        downloadUrl: 'https://cdn.example/app-$i.zpk',
        downloadSize: 1024,
      ),
  ];

  setUp(() async {
    ScrollOffsetMemory.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    tempDir = await Directory.systemTemp.createTemp('store_detail_scroll_');
    catalogService = StoreCatalogService(db: openTestStoreCatalogDb(tempDir));
    await catalogService.db.replaceCatalog(
      entryType: StoreEntryType.lightapp,
      deviceId: 'gtr4',
      deviceSource: 229,
      items: seedItems(40),
    );
  });

  tearDown(() async {
    await catalogService.close();
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  /// Pumps frames while letting Drift's background isolate answer queries.
  Future<void> settleWithIo(WidgetTester tester) async {
    for (int i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> pumpCatalog(WidgetTester tester) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final DeviceUsageStore usage = DeviceUsageStore(prefs: prefs);
    await usage.touchWatch('gtr4', at: DateTime.utc(2026, 6));

    await tester.pumpWidget(
      MaterialApp(
        home: StoreCatalogScreen(
          entryType: StoreEntryType.lightapp,
          catalog: DeviceCatalog(
            seed: <WatchModel>[seedWatch],
            httpClient: MockClient((_) async {
              fail('device catalog must not hit the network');
            }),
          ),
          catalogService: catalogService,
          deviceUsageStore: usage,
          downloadStorage: _QuietDownloadStorage(),
          browsePrefs: StoreBrowsePrefs(prefs: prefs),
          loadIcons: false,
        ),
      ),
    );
    await settleWithIo(tester);
  }

  ScrollPosition catalogScrollPosition(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      )
      .position;

  testWidgets('returning from detail keeps the catalog scroll offset', (
    WidgetTester tester,
  ) async {
    await pumpCatalog(tester);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1800));
    await settleWithIo(tester);

    final double before = catalogScrollPosition(tester).pixels;
    expect(before, greaterThan(500));

    final Finder visibleTile = find.byType(StoreItemTile).hitTestable().first;
    expect(visibleTile, findsOneWidget);
    await tester.tap(visibleTile);
    await settleWithIo(tester);
    expect(find.byType(StoreItemDetailScreen), findsOneWidget);

    await tester.pageBack();
    await settleWithIo(tester);

    expect(find.byType(StoreItemDetailScreen), findsNothing);
    expect(find.byType(StoreItemTile), findsWidgets);
    expect(catalogScrollPosition(tester).pixels, closeTo(before, 0.5));
  });

  testWidgets('toggling a star from detail keeps the catalog scroll offset', (
    WidgetTester tester,
  ) async {
    await pumpCatalog(tester);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1800));
    await settleWithIo(tester);

    final double before = catalogScrollPosition(tester).pixels;
    expect(before, greaterThan(500));

    await tester.tap(find.byType(StoreItemTile).hitTestable().first);
    await settleWithIo(tester);
    expect(find.byType(StoreItemDetailScreen), findsOneWidget);

    final Finder starButton = find.byTooltip('Star').first;
    await tester.tap(starButton);
    await settleWithIo(tester);

    await tester.pageBack();
    await settleWithIo(tester);

    expect(catalogScrollPosition(tester).pixels, closeTo(before, 0.5));
  });
}

class _QuietDownloadStorage extends DownloadStorage {
  @override
  Future<OutputFolder> loadSettings({bool force = false}) async => OutputFolder.defaults;

  @override
  Future<Map<String, ExistingDownloadMatch>> scanExistingMatches(
    Iterable<ExistingDownloadProbe> items, {
    bool forceReloadSettings = true,
  }) async => <String, ExistingDownloadMatch>{};
}
