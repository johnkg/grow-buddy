import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grow_buddy/backup.dart';
import 'package:grow_buddy/care.dart';
import 'package:grow_buddy/data/plant_guides.dart';
import 'package:grow_buddy/main.dart';
import 'package:grow_buddy/models.dart';
import 'package:grow_buddy/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _boot(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  await Store.instance.load();
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const GrowBuddyApp());
  await tester.pumpAndSettle();
}

/// Stands in for the file picker: remembers what was saved, hands back whatever [pick] holds.
class _FakeBackupIo implements BackupIo {
  String? savedName;
  String? savedText;
  String? pick;

  @override
  Future<bool> save(String fileName, String text) async {
    savedName = fileName;
    savedText = text;
    return true;
  }

  @override
  Future<String?> pickText() async => pick;
}

MyPlant _plant(
    {String id = 'p1',
    String guideId = 'pothos',
    String nick = 'Potty',
    int plantedDaysAgo = 10,
    int? wateredDaysAgo}) {
  final today = todayYmd();
  return MyPlant(
    id: id,
    guideId: guideId,
    nickname: nick,
    plantedOn: '${addDays(today, -plantedDaysAgo)}T08:00:00.000',
    lastWatered:
        wateredDaysAgo == null ? null : addDays(today, -wateredDaysAgo),
  );
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Settings'));
  await tester.pumpAndSettle();
}

void main() {
  test('snooze expires on the next local date without shifting the schedule', () {
    final plant = MyPlant(
      id: 'p1', guideId: 'custom', nickname: 'Mint',
      plantedOn: '2024-12-27T20:00:00', waterEveryDays: 2,
      lastWatered: '2024-12-28', snoozedOn: '2024-12-31',
    );
    final saved = Backup(plants: [plant], sales: [], sunHours: 4).encode();
    final restored = Backup.decode(saved).plants.single;
    expect(restored.watering(null, '2024-12-31')!.dueOn, '2024-12-30');
    expect(restored.reminder(null, '2024-12-31')!.dueOn, '2025-01-01');
    expect(restored.reminder(null, '2025-01-01')!.daysUntil, -2);
    expect(restored.lastWatered, '2024-12-28');
    expect(restored.logs, isEmpty);
    restored.status = 'sold';
    expect(restored.reminder(null, '2024-12-31'), isNull);
  });

  testWidgets('My plants snooze survives restore, supports undo and clears on watering',
      (tester) async {
    await _boot(tester);
    final store = Store.instance;
    final plant = _plant(wateredDaysAgo: 3)..waterEveryDays = 2;
    final legacy = Backup(plants: [plant], sales: [], sunHours: 4).encode();
    expect(legacy, isNot(contains('snoozedOn')));
    await store.restore(Backup.decode(legacy));
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }

    await tap('My plants');
    await tap('Overdue 1d');
    await tap('Snooze until tomorrow');
    expect(find.text('Snoozed'), findsOneWidget);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('1 watering check due'), findsNothing);
    expect(store.plants.single.logs, isEmpty);
    expect(store.plants.single.lastWatered, plant.lastWatered);
    final saved = store.exportBackup().encode();
    await store.restore(Backup.decode(legacy));
    await tester.pumpAndSettle();
    expect(find.text('Overdue 1d'), findsOneWidget);
    await store.restore(Backup.decode(saved));
    await tester.pumpAndSettle();
    await tap('Potty');
    expect(find.textContaining('Original due date'), findsOneWidget);
    await tap('Check soil');
    await tap('Undo snooze');
    expect(find.textContaining('1 day overdue'), findsOneWidget);
    expect(store.plants.single.logs, isEmpty);
    await tap('Check soil');
    await tap('Snooze until tomorrow');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('Snoozed');
    final reviewDay = todayYmd();
    expect(
      find.text('Check paused until ${addDays(reviewDay, 1)}. '
          'Original due date: ${addDays(reviewDay, -1)}. No watering logged.'),
      findsOneWidget,
    );
    await tap('I watered today');
    expect(find.text('Water in 2d'), findsOneWidget);
    await tap('Water in 2d');
    expect(find.text('Snooze until tomorrow'), findsNothing);
    await tap('Skip for now');
    await store.load();
    expect(store.plants.single.snoozedOn, isNull);
    expect(store.plants.single.waterEveryDays, 2);
    expect(store.plants.single.logs.single.text, 'Watered');
  });

  testWidgets('spot sunlight can be edited, cleared and restored independently of hours',
      (tester) async {
    await _boot(tester, prefs: {'sunHours': 3.5});
    final store = Store.instance;
    final legacy = store.exportBackup().encode();
    expect(store.activeSpot.exposure, isNull);

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), 'pothos');
    await tester.pumpAndSettle();
    await tap(find.textContaining('Direct afternoon sun:'));

    Future<void> editAndCheck(String choice, String? clue) async {
      await tap(find.text('Edit spot'));
      await tap(find.byKey(const Key('sunExposure')));
      await tap(find.text(choice).last);
      await tap(find.text('Save spot'));
      expect(find.byType(AlertDialog), findsNothing);
      await tap(find.widgetWithText(ListTile, 'Pothos'));
      expect(store.sunHours, 3.5);
      expect(find.text('Grow Buddy estimates'), findsOneWidget);
      if (clue == null) {
        expect(find.text('Checking light indoors'), findsNothing);
        expect(find.textContaining('Sunlight:'), findsNothing);
      } else {
        expect(find.text('Sunlight: $choice'), findsOneWidget);
        expect(find.textContaining(clue), findsOneWidget);
        expect(find.textContaining('Light Considerations for Indoor Plants'), findsOneWidget);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await editAndCheck('Bright indirect light', 'soft edges');
    final saved = store.exportBackup().encode();
    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString('growingSpots')!) as List;
    expect(stored.single['exposure'], 'brightIndirect');
    expect(store.activeSpot.withHours(2).exposure?.name, 'brightIndirect');
    await editAndCheck('Direct sun', 'sharp shadow');
    await editAndCheck('Low light', 'faint shadow');
    await editAndCheck('Not set', null);
    expect(store.activeSpot.toJson().containsKey('exposure'), isFalse);
    await store.restore(Backup.decode(saved));
    await store.load();
    expect(store.activeSpot.exposure?.name, 'brightIndirect');
    await store.restore(Backup.decode(legacy));
    await store.load();
    expect(store.activeSpot.exposure, isNull);
    expect(store.sunHours, 3.5);
  });

  testWidgets('pot drainage is optional, reversible and specific to a spot', (tester) async {
    await _boot(tester, prefs: {'sunHours': 3.5});
    final store = Store.instance;
    expect(store.activeSpot.hasDrainageHoles, isNull);

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), 'pothos');
    await tester.pumpAndSettle();
    await tap(find.textContaining('Direct afternoon sun:'));

    Future<void> editAndOpen(String choice) async {
      await tap(find.text('Edit spot'));
      await tap(find.widgetWithText(ChoiceChip, choice));
      await tap(find.text('Save spot'));
      await tap(find.widgetWithText(ListTile, 'Pothos'));
      expect(store.sunHours, 3.5);
      expect(find.text('Grow Buddy estimates'), findsOneWidget);
    }

    await editAndOpen('No');
    expect(find.text('Pot drainage holes: No'), findsOneWidget);
    expect(find.textContaining('removable inner pot'), findsOneWidget);
    expect(find.textContaining('Illinois Extension'), findsOneWidget);
    final saved = Backup.decode(store.exportBackup().encode());
    expect(saved.spots.single.hasDrainageHoles, isFalse);
    expect(saved.spots.single.withHours(5).hasDrainageHoles, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await editAndOpen('Yes');
    expect(find.textContaining('Empty the saucer'), findsOneWidget);
    expect(find.textContaining('removable inner pot'), findsNothing);
    expect(Backup.decode(store.exportBackup().encode()).spots.single.hasDrainageHoles, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await editAndOpen('Unset');
    expect(find.text('For ordinary pots'), findsNothing);
    expect(find.textContaining('Your notes for'), findsNothing);
    expect(store.activeSpot.toJson().containsKey('hasDrainageHoles'), isFalse);
    await store.restore(saved);
    await store.load();
    expect(store.activeSpot.hasDrainageHoles, isFalse);
  });

  testWidgets('plant details show only the active spot notes', (tester) async {
    await _boot(tester, prefs: {
      'growingSpots': jsonEncode([
        {'name': 'Patio', 'hours': 4, 'shade': 'Awning', 'heat': 'Warm wall', 'hasDrainageHoles': true, 'exposure': 'direct'},
        {'name': 'Gate', 'hours': 4, 'shade': 'Tree canopy', 'exposure': 'low'},
        {'name': 'Yard', 'hours': 4},
      ]),
    });

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    Future<void> openGuide() async {
      await tap(find.widgetWithText(ListTile, 'Pothos'));
      expect(find.text('Grow Buddy estimates'), findsOneWidget);
      expect(find.text(guideById('pothos')!.careSource!.light), findsOneWidget);
    }

    Future<void> switchSpot(String from, String to) async {
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(find.text(from));
      await tap(find.text(to).last);
      await openGuide();
    }

    await tester.enterText(find.byType(TextField), 'pothos');
    await tester.pumpAndSettle();
    await tap(find.textContaining('Direct afternoon sun:'));
    await openGuide();
    expect(find.text('Your notes for Patio'), findsOneWidget);
    expect(find.text('Shade: Awning'), findsOneWidget);
    expect(find.text('Heat: Warm wall'), findsOneWidget);
    expect(find.textContaining('do not change the fit rating'), findsOneWidget);

    expect(find.text('Pot drainage holes: Yes'), findsOneWidget);
    expect(find.text('Sunlight: Direct sun'), findsOneWidget);
    await switchSpot('Patio', 'Gate');
    expect(find.text('Sunlight: Low light'), findsOneWidget);
    expect(find.text('Sunlight: Direct sun'), findsNothing);
    expect(find.text('For ordinary pots'), findsNothing);
    expect(find.text('Your notes for Gate'), findsOneWidget);
    expect(find.text('Shade: Tree canopy'), findsOneWidget);
    expect(find.text('Shade: Awning'), findsNothing);
    expect(find.textContaining('Heat:'), findsNothing);

    await switchSpot('Gate', 'Yard');
    expect(find.text('Checking light indoors'), findsNothing);
    expect(find.textContaining('Your notes for'), findsNothing);
    expect(find.textContaining('Shade:'), findsNothing);
    expect(Store.instance.sunHours, 4);
  });

  testWidgets('legacy spot, switching, persistence and backup restore', (tester) async {
    final plants = jsonEncode([_plant().toJson()]);
    final sales = jsonEncode([
      Sale(id: 's', item: 'Pot', qty: 1, unitPrice: 10, cost: 3,
          date: '2026-10-01T00:00:00.000').toJson(),
    ]);
    await _boot(tester, prefs: {'sunHours': 3.5, 'plants': plants, 'sales': sales});
    final store = Store.instance;
    expect(store.spots.single.name, 'My spot');
    expect(store.sunHours, 3.5);

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.textContaining('Direct afternoon sun:'));
    await tap(find.text('Add spot'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, ' MY SPOT ');
    await tap(find.text('Save spot'));
    expect(find.text('Choose a different name'), findsOneWidget);
    await tester.enterText(fields.first, 'Deck');
    await tester.enterText(fields.at(1), 'Awning');
    await tester.enterText(fields.at(2), 'Warm wall');
    await tester.drag(find.byType(Slider).last, const Offset(800, 0));
    await tester.pumpAndSettle();
    await tap(find.text('Save spot'));
    expect(find.text('Shade: Awning'), findsOneWidget);
    expect(find.text('Heat: Warm wall'), findsOneWidget);
    expect(store.sunHours, 8);
    await tap(find.text('Deck'));
    await tap(find.text('My spot').last);
    expect(store.sunHours, 3.5);
    await tap(find.text('Edit spot'));
    await tester.enterText(fields.first, 'Garden');
    await tap(find.text('Save spot'));
    await store.load();
    expect(store.activeSpot.name, 'Garden');
    expect(store.spots.last.hours, 8);
    expect(store.plants.single.nickname, 'Potty');
    expect(store.sales.single.id, 's');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('plants'), plants);
    expect(prefs.getString('sales'), sales);

    final saved = store.exportBackup().encode();
    final legacy = jsonDecode(saved) as Map<String, dynamic>;
    legacy.remove('growingSpots');
    await store.restore(Backup.decode(jsonEncode(legacy)));
    await tester.pumpAndSettle();
    expect(store.spots.single.hours, 3.5);
    await store.restore(Backup.decode(saved));
    await tester.pumpAndSettle();
    await store.load();
    expect(store.activeSpot.name, 'Garden');
    expect(store.spots.last.heat, 'Warm wall');
    expect(store.spots.last.shade, 'Awning');
    expect(store.plants.single.nickname, 'Potty');
    expect(store.sales.single.id, 's');
  });

  test('invalid growing spots cannot be imported', () {
    final backup = Backup(plants: [], sales: [], sunHours: 4);
    final doc = jsonDecode(backup.encode()) as Map<String, dynamic>;
    doc['growingSpots'] = [{'name': 'Deck', 'hours': 4, 'exposure': 'unknown'}];
    expect(() => Backup.decode(jsonEncode(doc)), throwsFormatException);
    doc['growingSpots'] = [{'name': 'Deck', 'hours': 9}];
    expect(() => Backup.decode(jsonEncode(doc)), throwsFormatException);
    doc['growingSpots'] = [{'name': 'Deck', 'hours': 4, 'hasDrainageHoles': 'false'}];
    expect(() => Backup.decode(jsonEncode(doc)), throwsFormatException);
  });

  testWidgets('guide filters names and ranks by saved afternoon sun', (tester) async {
    await _boot(tester);
    expect(Store.instance.spots.single.hours, 4);
    final search = find.byType(TextField);
    await tester.enterText(search, '  SANSEVIERIA ');
    await tester.pumpAndSettle();
    expect(find.textContaining('Snake plant'), findsOneWidget);
    expect(find.text('Aloe vera'), findsNothing);
    await tester.enterText(search, 'nonexistent');
    await tester.pumpAndSettle();
    expect(find.textContaining('No plants found'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Aloe vera'), findsOneWidget);

    await tester.tap(find.textContaining('Direct afternoon sun:'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider), const Offset(-800, 0));
    await tester.pumpAndSettle();
    await Store.instance.load();
    expect(Store.instance.sunHours, 0);
    final topResult = plantGuides.firstWhere(
      (g) => checkFit(g, 0).verdict == Verdict.good,
    );
    final results = find.byWidgetPredicate(
      (widget) => widget is ListTile && widget.trailing is Chip,
    );
    expect(
      find.descendant(of: results.first, matching: find.text(topResult.name)),
      findsOneWidget,
    );
  });

  const extension = 'https://plants.ces.ncsu.edu/plants';
  const nparks = 'https://www.nparks.gov.sg/florafaunaweb/flora';
  const references = {
    'sansevieria': '$extension/dracaena-trifasciata/',
    'aloe': '$extension/aloe-vera/',
    'pothos': '$extension/epipremnum-aureum/',
    'basil': '$nparks/6/6/6695',
    'mint': '$nparks/4/9/4946',
    'sili': '$nparks/6/5/6522',
    'calamansi': 'https://ati2.da.gov.ph/ati-4a/content/sites/default/files/2022-09/WEEDIBLES%20AND%20WEEDICINALS%20Plus%20Edible%20Flowers%20and%20More.pdf#page=76',
    'pechay': 'https://ati2.da.gov.ph/ati-7/content/sites/default/files/users/user16/PECHAY%20final_2.pdf#page=2',
    'gumamela': '$nparks/2/0/2095',
    'lemongrass': '$nparks/1/9/1918',
    'pandan': '$nparks/2/2/2299',
    'kangkong': '$nparks/1/4/1422',
    'malunggay': '$nparks/3/0/3034',
    'eggplant': '$nparks/2/4/2459',
    'tomato': '$nparks/5/7/5772',
    'okra': '$nparks/1/5/1581',
    'lettuce': '$nparks/5/9/5959',
    'cubanoregano': '$nparks/3/7/3717',
    'jade': '$extension/crassula-ovata/',
    'zz': '$extension/zamioculcas-zamiifolia/',
    'spider': '$extension/chlorophytum-comosum/',
    'peacelily': '$extension/spathiphyllum/',
    'philodendron': '$extension/philodendron-hederaceum/',
    'monstera': '$extension/monstera-deliciosa/',
    'ixora': '$extension/ixora-coccinea/',
    'portulaca': '$extension/portulaca-grandiflora/',
    'rubber': '$extension/ficus-elastica/',
    'echeveria': '$extension/echeveria/',
    'bougainvillea': '$extension/bougainvillea-glabra/',
    'cactus': '$extension/mammillaria-vetula/',
  };

  test('each catalog entry has a tested care reference', () {
    expect(plantGuides.map((g) => g.id), unorderedEquals(references.keys));
  });

  for (final entry in references.entries) {
    testWidgets('search to care details for ${entry.key}', (tester) async {
      await _boot(tester);
      final guide = guideById(entry.key)!;
      final query = switch (entry.key) {
        'lemongrass' => 'tanglad',
        'kangkong' => 'water spinach',
        'malunggay' => 'malunggay',
        'eggplant' => 'talong',
        'tomato' => 'TOMAT',
        'okra' => 'okra',
        'jade' => 'JADE',
        'zz' => 'zz',
        'rubber' => 'rubber',
        'echeveria' => 'ECHEV',
        'bougainvillea' => 'bogambilya',
        'cactus' => 'small types',
        'ixora' => 'santan',
        'portulaca' => 'VIETNAM ROSE',
        'philodendron' => 'HEARTLEAF',
        'monstera' => 'deliciosa',
        'spider' => 'SPIDER',
        'peacelily' => 'peace',
        'lettuce' => 'LETT',
        'cubanoregano' => 'oregano',
        _ => guide.name,
      };
      if (entry.key == 'portulaca') {
        await tester.enterText(find.byType(TextField), 'Portulaca (moss rose)');
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ListTile, guide.name), findsOneWidget);
      }
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, guide.name));
      await tester.pumpAndSettle();

      expect(find.text('Grow Buddy estimates'), findsOneWidget);
      expect(find.text(guide.water), findsOneWidget);
      expect(find.text(guide.soil), findsOneWidget);
      final tropical = entry.value.startsWith(nparks);
      final publisher = switch (entry.key) {
        'calamansi' => 'Philippine DA · Agricultural Training Institute IV-A · Weedibles, p. 76',
        'pechay' => 'Philippine DA · Agricultural Training Institute VII · Pechay Production Guide, p. 2',
        _ when tropical => 'Singapore NParks · Flora & Fauna Web',
        _ => 'NC State Extension · Plant Toolbox',
      };
      expect(find.text(publisher), findsOneWidget);
      if (entry.key == 'pandan') {
        expect(find.text('Pandanus amaryllifolius'), findsOneWidget);
        expect(find.textContaining('excess water drain away'), findsOneWidget);
      } else if (entry.key == 'kangkong') {
        expect(find.text('Ipomoea aquatica'), findsOneWidget);
        expect(find.text('Kangkong tolerates waterlogged soil.'), findsOneWidget);
      } else if (entry.key == 'malunggay') {
        expect(find.text('Moringa oleifera'), findsOneWidget);
        expect(find.textContaining('tolerate dry periods'), findsOneWidget);
      } else if (entry.key == 'eggplant') {
        expect(find.text('Solanum melongena'), findsOneWidget);
        expect(find.textContaining('sandy loam'), findsOneWidget);
      } else if (entry.key == 'tomato') {
        expect(find.text('Solanum lycopersicum'), findsOneWidget);
        expect(find.textContaining('avoid waterlogging'), findsOneWidget);
      } else if (entry.key == 'okra') {
        expect(find.text('Abelmoschus esculentus'), findsOneWidget);
        expect(find.textContaining('moderate amounts'), findsOneWidget);
      } else if (entry.key == 'lettuce') {
        expect(find.text('Lactuca sativa'), findsOneWidget);
        expect(find.textContaining('temperate climate'), findsOneWidget);
      } else if (entry.key == 'cubanoregano') {
        expect(find.text('Coleus amboinicus'), findsOneWidget);
        expect(find.text('Choose a spot with partial shade.'), findsOneWidget);
        expect(find.textContaining('Tolerates sun well'), findsNothing);
      } else if (entry.key == 'jade') {
        expect(find.text('Crassula ovata'), findsOneWidget);
        expect(find.textContaining('Outdoors, choose partial shade'), findsOneWidget);
      } else if (entry.key == 'zz') {
        expect(find.text('Zamioculcas zamiifolia'), findsOneWidget);
        expect(find.textContaining('also tolerate low light'), findsOneWidget);
      } else if (entry.key == 'spider') {
        expect(find.text('Chlorophytum comosum'), findsOneWidget);
        expect(find.textContaining('moderate, indirect light'), findsOneWidget);
      } else if (entry.key == 'peacelily') {
        expect(find.text('Spathiphyllum'), findsOneWidget);
        expect(find.textContaining('partial to deep shade'), findsOneWidget);
      } else if (entry.key == 'philodendron') {
        expect(find.text('Philodendron hederaceum'), findsOneWidget);
        expect(find.textContaining('tolerates lower light'), findsOneWidget);
      } else if (entry.key == 'monstera') {
        expect(find.text('Swiss cheese plant (Monstera deliciosa)'), findsOneWidget);
        expect(find.textContaining('Variegated plants need more light'), findsOneWidget);
      } else if (entry.key == 'ixora') {
        expect(find.text('Example — Ixora coccinea'), findsOneWidget);
        expect(find.textContaining('Alkaline soil'), findsOneWidget);
      } else if (entry.key == 'portulaca') {
        expect(find.text('Portulaca grandiflora'), findsOneWidget);
        expect(find.textContaining('crown rot'), findsOneWidget);
      } else if (entry.key == 'rubber') {
        expect(find.text('Ficus elastica'), findsOneWidget);
      } else if (entry.key == 'echeveria') {
        expect(find.text('Echeveria · Genus guidance'), findsOneWidget);
      } else if (entry.key == 'bougainvillea') {
        expect(find.text('Example — Bougainvillea glabra'), findsOneWidget);
      } else if (entry.key == 'cactus') {
        expect(find.textContaining('Mammillaria vetula'), findsOneWidget);
        expect(find.textContaining('Other small cacti'), findsOneWidget);
      } else if (tropical) {
        expect(find.textContaining('Example —'), findsOneWidget);
      }
      expect(find.text(guide.careSource!.light), findsOneWidget);
      expect(tester.widget<SelectableText>(find.byType(SelectableText)).data,
          entry.value);
      expect(find.textContaining('separate app estimate'), findsOneWidget);
      if (entry.key == 'pechay') {
        expect(find.textContaining('Shelter seedlings'), findsOneWidget);
      }
    });
  }

  testWidgets('guide -> start growing -> shows in My plants -> add log',
      (tester) async {
    await _boot(tester);
    expect(find.text('Plant guide'), findsOneWidget);

    await tester.tap(find.textContaining('Snake plant').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start growing'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Snakey');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(Store.instance.plants.single.nickname, 'Snakey');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('My plants'));
    await tester.pumpAndSettle();
    expect(find.text('Snakey'), findsOneWidget);

    await tester.tap(find.text('Snakey'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add log'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Watered');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Watered'), findsOneWidget);

    await tester.tap(find.text('Ready to sell'));
    await tester.pumpAndSettle();
    expect(Store.instance.plants.single.status, 'ready');
  });

  testWidgets('record a sale updates totals', (tester) async {
    await _boot(tester);
    await tester.tap(find.text('Sales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record sale'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Pothos 4" pot');
    await tester.enterText(fields.at(1), '2');
    await tester.enterText(fields.at(2), '150');
    await tester.enterText(fields.at(3), '60');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('₱300.00'), findsWidgets);
    expect(find.text('₱240.00'), findsOneWidget);
  });

  testWidgets('diagnose quick check lists causes', (tester) async {
    await _boot(tester);
    await tester.tap(find.text('Diagnose'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilterChip).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quick check'));
    await tester.pumpAndSettle();
    expect(find.text('Likely causes'), findsOneWidget);
  });

  testWidgets('settings dialog saves server URL', (tester) async {
    await _boot(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Server URL'), 'http://example.test:8787');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(Store.instance.serverUrl, 'http://example.test:8787');
  });

  test('watering groups follow calendar days and keep ties in saved order', () {
    MyPlant seed(String id) => MyPlant(
          id: id,
          guideId: 'unlisted',
          nickname: id,
          plantedOn: '2024-02-28T23:30:00',
          waterEveryDays: 1,
        );
    final plants = [
      seed('unknown')..waterEveryDays = null,
      seed('b'),
      seed('a')..status = 'ready',
      seed('sold')..status = 'sold',
    ];
    final rows = careRows(plants, '2024-02-29');
    expect(rows.map((r) => r.plant.id), ['b', 'a', 'unknown', 'sold']);
    expect(rows.map((r) => r.water?.state),
        [WaterState.today, WaterState.today, null, null]);
    expect(careRows(plants, '2024-02-28').first.water!.state, WaterState.ok);
    expect(careRows(plants, '2024-03-01').first.water!.daysUntil, -1);
    expect(plants.first.id, 'unknown');
  });

  testWidgets('My plants groups restored reminders and moves only the watered plant',
      (tester) async {
    await _boot(tester);
    final store = Store.instance;
    final plants = [
      _plant(id: 'sold', nick: 'Sold pot')..status = 'sold',
      _plant(id: 'future', nick: 'Later pot', wateredDaysAgo: 1),
      _plant(id: 'today', nick: 'Today pot', plantedDaysAgo: 5),
      _plant(id: 'late', nick: 'Late pot', wateredDaysAgo: 6),
      _plant(id: 'first', nick: 'First pot', wateredDaysAgo: 5)
        ..waterEveryDays = 2,
    ];
    await store.restore(Backup.decode(jsonEncode({
      'app': 'grow_buddy',
      'version': 1,
      'plants': plants.map((p) => p.toJson()).toList(),
      'sales': [],
      'sunHours': 3.5,
    })));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My plants'));
    await tester.pumpAndSettle();
    double y(String label) => tester.getTopLeft(find.text(label)).dy;
    expect(find.text('3 watering checks due'), findsOneWidget);
    final labels = [
      'Overdue', 'First pot', 'Late pot', 'Due today', 'Today pot',
      'Upcoming', 'Later pot', 'No reminder', 'Sold pot',
    ];
    for (var i = 1; i < labels.length; i++) {
      expect(y(labels[i - 1]), lessThan(y(labels[i])));
    }
    expect(store.plants.every((p) => p.logs.isEmpty), isTrue);
    final prefs = await SharedPreferences.getInstance();
    final before = prefs.getString('plants');
    await tester.tap(find.text('Overdue 3d'));
    await tester.pumpAndSettle();
    expect(find.text('Check soil for First pot'), findsOneWidget);
    expect(find.text(guideById('pothos')!.water), findsOneWidget);
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(find.text('3 watering checks due'), findsOneWidget);
    expect(find.text('No watering logged for First pot. Due date unchanged.'), findsOneWidget);
    expect(store.plants.last.lastWatered, plants.last.lastWatered);
    expect(store.plants.last.waterEveryDays, 2);
    expect(store.plants.last.logs, isEmpty);
    expect(prefs.getString('plants'), before);

    await tester.tap(find.text('Overdue 3d'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I watered today'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No watering logged'), findsNothing);
    expect(find.text('2 watering checks due'), findsOneWidget);
    expect(y('First pot'), greaterThan(y('Upcoming')));
    expect(y('First pot'), lessThan(y('Later pot')));
    expect(find.text('Water in 2d'), findsOneWidget);
    await store.load();
    expect(store.plants.map((p) => p.id), plants.map((p) => p.id));
    expect(store.plants.last.waterEveryDays, 2);
    expect(store.plants.last.logs.single.text, 'Watered');
    expect(store.plants.take(4).every((p) => p.logs.isEmpty), isTrue);
    expect(store.sunHours, 3.5);
  });

  testWidgets(
      'my plants: overdue badge, ready estimate, confirmation logs watering once',
      (tester) async {
    await _boot(tester);
    final p =
        _plant(wateredDaysAgo: 8); // pothos waters every 5 days -> 3 days late
    Store.instance.plants.add(p);
    await tester.tap(find.text('My plants'));
    await tester.pumpAndSettle();
    expect(find.text('Overdue 3d'), findsOneWidget);
    expect(find.textContaining('Ready ~'), findsOneWidget);

    await tester.tap(find.text('Overdue 3d'));
    await tester.pumpAndSettle();
    expect(p.logs, isEmpty);
    await tester.tap(find.text('I watered today'));
    await tester.pumpAndSettle();
    expect(find.text('Water in 5d'), findsOneWidget);
    expect(p.lastWatered, todayYmd());
    expect(p.logs.first.text, 'Watered');
  });

  testWidgets(
      'my plants: never-watered plant counts from the planting date; sold plants show no badge',
      (tester) async {
    await _boot(tester);
    Store.instance.plants.add(_plant(plantedDaysAgo: 5)); // due today
    Store.instance.plants.add(_plant(id: 'p2', nick: 'Gone')..status = 'sold');
    await tester.tap(find.text('My plants'));
    await tester.pumpAndSettle();
    expect(find.text('Water today'), findsOneWidget);
    expect(find.textContaining('Water in'), findsNothing);
    expect(find.textContaining('Overdue'), findsNothing);
  });

  testWidgets('soil check supports a custom schedule without a guide', (tester) async {
    await _boot(tester);
    final plant = _plant(guideId: 'unlisted', plantedDaysAgo: 2)
      ..waterEveryDays = 2;
    Store.instance.plants.add(plant);
    await tester.tap(find.text('My plants'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Water today'));
    await tester.pumpAndSettle();
    expect(find.text('Check soil for Potty'), findsOneWidget);
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(plant.lastWatered, isNull);
    expect(plant.logs, isEmpty);
    expect(find.text('Water today'), findsOneWidget);
  });

  testWidgets('plant detail: water button and custom interval', (tester) async {
    await _boot(tester);
    final p = _plant(wateredDaysAgo: 8);
    Store.instance.plants.add(p);
    await tester.tap(find.text('My plants'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Potty'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 days overdue'), findsOneWidget);
    expect(find.text('Every 5 days'), findsOneWidget);

    await tester.tap(find.text('Check soil'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.textContaining('No watering logged'), findsNothing);
    await tester.tap(find.text('Check soil'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(find.text('No watering logged for Potty. Due date unchanged.'), findsOneWidget);
    expect(p.logs, isEmpty);
    expect(find.textContaining('3 days overdue'), findsOneWidget);
    await tester.tap(find.text('Check soil'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I watered today'));
    await tester.pumpAndSettle();
    expect(find.textContaining('In 5 days'), findsOneWidget);

    await tester.tap(find.text('Every 5 days'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter whole days, from 1 to 90.'), findsOneWidget);
    expect(p.waterEveryDays, isNull);

    await tester.tap(find.text('Every 5 days'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(p.waterEveryDays, 2);
    expect(find.text('Every 2 days (yours)'), findsOneWidget);

    await tester.tap(find.text('Every 2 days (yours)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(p.waterEveryDays, isNull);
    expect(find.text('Every 5 days'), findsOneWidget);
  });

  testWidgets('sale linked to a plant marks it sold and feeds the insights',
      (tester) async {
    await _boot(tester);
    final p = _plant();
    Store.instance.plants.add(p);
    await tester.tap(find.text('Sales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record sale'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButtonFormField<MyPlant?>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Potty').last);
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    expect(tester.widget<TextFormField>(fields.at(0)).controller!.text,
        guideById('pothos')!.name);
    await tester.enterText(fields.at(1), '2');
    await tester.enterText(fields.at(2), '100');
    await tester.enterText(fields.at(3), '50');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final sale = Store.instance.sales.single;
    expect(sale.plantId, 'p1');
    expect(sale.guideId, 'pothos');
    expect(p.status, 'sold');
    expect(find.textContaining('Margin 75%'), findsOneWidget);
    expect(find.textContaining('Potty'),
        findsOneWidget); // plant name on the sale row

    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('By month'), findsOneWidget);
    expect(find.text('By plant, best profit first'), findsOneWidget);
    expect(find.text(guideById('pothos')!.name), findsOneWidget);
    expect(find.textContaining('2 sold'), findsWidgets);
  });

  testWidgets('unticking "mark as sold" keeps the plant growing',
      (tester) async {
    await _boot(tester);
    final p = _plant();
    Store.instance.plants.add(p);
    await tester.tap(find.text('Sales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record sale'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<MyPlant?>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Potty').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(2), '90');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(Store.instance.sales.single.plantId, 'p1');
    expect(p.status, 'growing');
  });

  testWidgets('insights: empty state, and unlinked sales are grouped',
      (tester) async {
    await _boot(tester);
    await tester.tap(find.text('Sales'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('Record a sale to see insights.'), findsOneWidget);

    Store.instance.sales.add(Sale(
      id: 's1',
      item: 'Mystery',
      qty: 1,
      unitPrice: 80,
      cost: 95,
      date: '${todayYmd()}T09:00:00.000',
    ));
    await Store.instance.updatePlant(); // just notifies listeners
    await tester.pumpAndSettle();
    expect(find.text('Not linked to a plant'), findsOneWidget);
    expect(find.textContaining('Pick a plant when recording a sale'),
        findsOneWidget);
  });

  group('backup', () {
    late _FakeBackupIo io;

    setUp(() {
      io = _FakeBackupIo();
      BackupIo.current = io;
    });
    tearDown(() => BackupIo.current = FilePickerBackupIo());

    testWidgets('export hands the whole data set to the file saver',
        (tester) async {
      await _boot(tester);
      Store.instance.plants.add(_plant());
      Store.instance.sunHours = 3;
      await _openSettings(tester);
      await tester.ensureVisible(find.text('Export backup'));
      await tester.tap(find.text('Export backup'));
      await tester.pumpAndSettle();

      expect(io.savedName, startsWith('grow-buddy-backup-'));
      expect(io.savedName, endsWith('.json'));
      final back = Backup.decode(io.savedText!);
      expect(back.plants.single.nickname, 'Potty');
      expect(back.sunHours, 3);
      expect(find.textContaining('Backup saved as grow-buddy-backup-'),
          findsOneWidget);
    });

    testWidgets('import replaces the data after confirming', (tester) async {
      await _boot(tester);
      Store.instance.plants.add(_plant(nick: 'Old'));
      io.pick = Backup(
        plants: [
          _plant(id: 'a', nick: 'New A'),
          _plant(id: 'b', nick: 'New B')
        ],
        sales: [
          Sale(
              id: 's',
              item: 'X',
              qty: 1,
              unitPrice: 10,
              cost: 1,
              date: '2026-10-01T00:00:00.000'),
        ],
        sunHours: 6,
      ).encode();
      await _openSettings(tester);
      await tester.ensureVisible(find.text('Import backup'));
      await tester.tap(find.text('Import backup'));
      await tester.pumpAndSettle();
      expect(find.textContaining('This backup has 2 plants and 1 sales'),
          findsOneWidget);
      expect(find.textContaining('The 1 plants and 0 sales'), findsOneWidget);

      await tester.tap(find.text('Replace'));
      await tester.pumpAndSettle();
      expect(Store.instance.plants.map((p) => p.nickname), ['New A', 'New B']);
      expect(Store.instance.sales.length, 1);
      expect(Store.instance.sunHours, 6);
      expect(find.text('Restored 2 plants and 1 sales.'), findsOneWidget);
    });

    testWidgets('cancelling the confirmation keeps current data',
        (tester) async {
      await _boot(tester);
      Store.instance.plants.add(_plant(nick: 'Old'));
      io.pick = Backup(plants: [], sales: [], sunHours: 4).encode();
      await _openSettings(tester);
      await tester.ensureVisible(find.text('Import backup'));
      await tester.tap(find.text('Import backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(Store.instance.plants.single.nickname, 'Old');
    });

    testWidgets('a bad file shows a message and changes nothing',
        (tester) async {
      await _boot(tester);
      Store.instance.plants.add(_plant(nick: 'Old'));
      io.pick = 'definitely not a backup';
      await _openSettings(tester);
      await tester.ensureVisible(find.text('Import backup'));
      await tester.tap(find.text('Import backup'));
      await tester.pumpAndSettle();
      expect(find.text('That file is not valid JSON.'), findsOneWidget);
      expect(Store.instance.plants.single.nickname, 'Old');
    });

    testWidgets('picking nothing is a quiet no-op', (tester) async {
      await _boot(tester);
      io.pick = null;
      await _openSettings(tester);
      await tester.ensureVisible(find.text('Import backup'));
      await tester.tap(find.text('Import backup'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backupMessage')), findsNothing);
    });
  });
}
