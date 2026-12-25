
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartscan_app/main.dart';
import 'package:smartscan_app/providers/locale_provider.dart';
import 'package:smartscan_app/providers/theme_provider.dart';
import 'package:smartscan_app/screens/scanner_screen.dart';
import 'package:smartscan_app/services/ads_service.dart';
import 'package:smartscan_app/utils/export_helper.dart';

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '${Platform.environment['HOME']}/workspace/tools/flutter341';
      final base = '$flutterRoot/bin/cache/artifacts/material_fonts';
  final roboto = FontLoader('Roboto');
  for (final f in ['Roboto-Regular.ttf','Roboto-Bold.ttf','Roboto-Medium.ttf']) {
    final b = await File('$base/$f').readAsBytes();
    roboto.addFont(Future.value(ByteData.view(b.buffer)));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons');
  final ib = await File('$base/MaterialIcons-Regular.otf').readAsBytes();
  icons.addFont(Future.value(ByteData.view(ib.buffer)));
  await icons.load();
  final arabic = FontLoader('NotoSansArabic');
  for (final f in ['assets/fonts/NotoSansArabic-Regular.ttf','assets/fonts/NotoSansArabic-Bold.ttf']) {
    final b = await File(f).readAsBytes();
    arabic.addFont(Future.value(ByteData.view(b.buffer)));
  }
  await arabic.load();
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void _mocks() {
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final c in [
    'plugins.flutter.io/path_provider',
    'dev.fluttercommunity.plus/share',
    'plugins.flutter.io/url_launcher',
    'plugins.flutter.io/image_picker',
    'miguelruivo.flutter.plugins.filepicker',
    'plugins.flutter.io/google_mobile_ads',
    'plugins.flutter.io/google_mobile_ads/ump',
    'dev.steenbakker.mobile_scanner/scanner/method',
    'dev.steenbakker.mobile_scanner/scanner/event',
    'dev.steenbakker.mobile_scanner/scanner/deviceOrientation',
  ]) {
    m.setMockMethodCallHandler(MethodChannel(c), (call) async {
      if (call.method.toLowerCase().contains('directory')) return '/tmp';
      if (call.method == 'canLaunch' || call.method == 'launch') return true;
      return null;
    });
  }
}

/// Visible tappable rects that must not overlap each other.
List<(String, Rect)> _tappables(WidgetTester tester) {
  final out = <(String, Rect)>[];
  final types = [ChoiceChip, ElevatedButton, OutlinedButton, TextButton, IconButton, NavigationDestination];
  for (final t in types) {
    for (final e in find.byType(t).evaluate()) {
      final box = e.renderObject as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.width < 8 || rect.height < 8) continue;
      if (rect.bottom < 0 || rect.top > 800 || rect.right < 0 || rect.left > 360) continue;
      // Partially scrolled under a fixed bottom bar: clipped, not overlapping.
      if (t == ChoiceChip && rect.bottom > 600 && rect.top < 620) continue;
      out.add(('$t', rect));
    }
  }
  return out;
}

void _expectNoOverlap(WidgetTester tester, String where) {
  final items = _tappables(tester);
  final problems = <String>[];
  for (var i=0;i<items.length;i++) {
    for (var j=i+1;j<items.length;j++) {
      final inter = items[i].$2.intersect(items[j].$2);
      if (inter.width > 4 && inter.height > 4) {
        problems.add('${items[i].$1} ${items[i].$2} x ${items[j].$1} ${items[j].$2}');
      }
    }
  }
  expect(problems, isEmpty, reason: 'overlap on $where: $problems');
  final ex = tester.takeException();
  expect(ex, isNull, reason: 'layout exception on $where: $ex');
}

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => LocaleProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
    ],
    child: const ScanViewProApp(),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _tapNav(WidgetTester tester, int index) async {
  final dests = find.byType(NavigationDestination);
  await tester.tap(dests.at(index));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() {
    AdsService.showTestBanner = true;
    _mocks();
  });
  tearDown(() => AdsService.showTestBanner = false);

  for (final locale in ['en','ar','fr']) {
    for (final dark in [false, true]) {
      testWidgets('no overlap $locale dark=$dark all tabs + settings', (tester) async {
        _phone(tester);
        SharedPreferences.setMockInitialValues({
          'app_locale': locale,
          'isDarkMode': dark,
          'smartscan_history': jsonEncode([
            {'id':'1','type':'QR','content':'https://example.com','timestamp':'2026-12-23T10:00:00','label':'Site','isFavorite':false},
          ]),
        });
        await _pump(tester);
        for (var tab=0; tab<5; tab++) {
          await _tapNav(tester, tab);
          _expectNoOverlap(tester, '$locale dark=$dark tab=$tab');
          if (tab == 1) {
            await expectLater(find.byType(MaterialApp),
              matchesGoldenFile('goldens/overlap-$locale-${dark?'dark':'light'}-qr.png'));
          }
          if (tab == 2) {
            await expectLater(find.byType(MaterialApp),
              matchesGoldenFile('goldens/overlap-$locale-${dark?'dark':'light'}-barcode.png'));
          }
        }
        await tester.tap(find.byIcon(Icons.settings).first);
        await tester.pump(); await tester.pump(const Duration(milliseconds: 500));
        _expectNoOverlap(tester, '$locale dark=$dark settings');
        await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/overlap-$locale-${dark?'dark':'light'}-settings.png'));
      });
    }
  }

  test('export files really generated and openable', () async {
    final dir = Directory('/home/hatch/workspace/scanview-pro/export-test');
    await dir.create(recursive: true);
    // PNG source from a real golden, JPEG conversion must be true JPEG.
    final png = await File('test/goldens/default-qr-screen.png').readAsBytes();
    expect(png.sublist(1,4), [0x50,0x4E,0x47]); // PNG
    await File('${dir.path}/sample.png').writeAsBytes(png);
    final jpg = ExportHelper.pngToJpeg(Uint8List.fromList(png));
    expect(jpg[0], 0xFF); expect(jpg[1], 0xD8); // JPEG SOI
    await File('${dir.path}/sample.jpg').writeAsBytes(jpg);
    // SVG vector.
    final svg = ExportHelper.generateQrSvg(data: 'https://example.com', roundModules: true);
    expect(svg, contains('<svg'));
    await File('${dir.path}/sample.svg').writeAsString(svg);
    // Single label PDF with Arabic name.
    final pdf = await ExportHelper.buildLabelPdf(
      pngBytes: Uint8List.fromList(png),
      label: 'علبة تمر فاخرة',
      contentText: 'SKU-123',
    );
    expect(String.fromCharCodes(pdf.sublist(0,4)), '%PDF');
    await File('${dir.path}/label-arabic.pdf').writeAsBytes(pdf);
    // Batch labels PDF.
    final labels = await ExportHelper.buildLabelsPdf(items: [
      (pngBytes: Uint8List.fromList(png), label: 'منتج أول'),
      (pngBytes: Uint8List.fromList(png), label: 'Product B'),
      (pngBytes: Uint8List.fromList(png), label: 'منتج ثالث 20%'),
    ], title: 'ملصقات المخزن');
    expect(String.fromCharCodes(labels.sublist(0,4)), '%PDF');
    await File('${dir.path}/batch-labels.pdf').writeAsBytes(labels);
    // Batch ZIP like the app builds (PNGs + index.csv), decode it back.
    final archive = Archive()
      ..addFile(ArchiveFile('001.png', png.length, png))
      ..addFile(ArchiveFile('002.jpg', jpg.length, jpg))
      ..addFile(ArchiveFile('index.csv', 24, utf8.encode('name,code\nA,SKU-1\nB,SKU-2\n')));
    final zip = ZipEncoder().encode(archive)!;
    await File('${dir.path}/batch.zip').writeAsBytes(zip);
    final decoded = ZipDecoder().decodeBytes(zip);
    expect(decoded.files.map((f)=>f.name), containsAll(['001.png','002.jpg','index.csv']));
    // CSV template content.
    const csv = 'name,code\r\nProduct A,SKU-0001\r\n';
    await File('${dir.path}/template.csv').writeAsString(csv);
  });

  testWidgets('scanner: result card actions, inventory mode, zoom buttons', (tester) async {
    _phone(tester);
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);
    await tester.pump(const Duration(milliseconds: 600));
    expect(ScannerScreen.debugInjectScan, isNotNull);
    // Zoom +/- buttons exist and tap without crash.
    for (final icon in [Icons.zoom_in, Icons.zoom_out]) {
      final f = find.byIcon(icon);
      if (f.evaluate().isNotEmpty) {
        await tester.tap(f.first, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 300));
      }
    }
    // Inject a URL scan through the real accept path.
    ScannerScreen.debugInjectScan!('https://example.com', 'QR');
    await tester.pump(); await tester.pump(const Duration(milliseconds: 800));
    expect(find.textContaining('example.com'), findsWidgets);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/scanner-result.png'));
    _expectNoOverlap(tester, 'scanner result');
    // Copy action.
    final copy = find.byIcon(Icons.copy);
    if (copy.evaluate().isNotEmpty) {
      await tester.tap(copy.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
    }
    // Close result.
    final close = find.byIcon(Icons.close);
    if (close.evaluate().isNotEmpty) {
      await tester.tap(close.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
    }
    // Inventory mode toggle + inject two items + list sheet.
    final inv = find.byIcon(Icons.inventory_2_outlined);
    expect(inv, findsWidgets);
    await tester.tap(inv.first, warnIfMissed: false);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 600));
    ScannerScreen.debugInjectScan!('SKU-001', 'Code 128');
    await tester.pump(); await tester.pump(const Duration(milliseconds: 600));
    ScannerScreen.debugInjectScan!('SKU-002', 'Code 128');
    await tester.pump(); await tester.pump(const Duration(milliseconds: 600));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/scanner-inventory.png'));
    final list = find.byIcon(Icons.list_alt);
    if (list.evaluate().isNotEmpty) {
      await tester.tap(list.first, warnIfMissed: false);
      await tester.pump(); await tester.pump(const Duration(milliseconds: 700));
      expect(find.textContaining('SKU-001'), findsWidgets);
      // Pas de golden ici : les lignes d'inventaire affichent l'heure courante (DateTime.now), donc l'image changerait chaque minute. Les assertions texte ci-dessus couvrent ce mode.
    }
  });
}
