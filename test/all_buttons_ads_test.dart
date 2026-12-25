
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartscan_app/main.dart';
import 'package:smartscan_app/providers/locale_provider.dart';
import 'package:smartscan_app/providers/theme_provider.dart';
import 'package:smartscan_app/services/ads_service.dart';

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ??           '${Platform.environment['HOME']}/workspace/tools/flutter341';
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

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => LocaleProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
    ],
    child: const ScanViewProApp(),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _tapText(WidgetTester tester, String text, {bool last=false}) async {
  final f = find.text(text);
  expect(f, findsWidgets, reason: 'missing $text');
  final target = last ? f.last : f.first;
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(target, warnIfMissed: false);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _scrollTap(WidgetTester tester, Finder f) async {
  for (var i=0;i<15 && f.evaluate().isEmpty;i++) {
    final scroll = find.byType(Scrollable);
    if (scroll.evaluate().isEmpty) break;
    await tester.dragFrom(const Offset(180, 560), const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 250));
  }
  expect(f, findsWidgets);
  await tester.ensureVisible(f.first);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(f.first, warnIfMissed: false);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() {
    AdsService.showTestBanner = true;
    AdsService.privacyOptionsRequiredOverride = true;
    final history = [
      {'id':'1','type':'QR','content':'https://example.com','format':null,'timestamp':'2026-12-23T10:00:00','label':'My site','isFavorite':false},
      {'id':'2','type':'Barcode','content':'CODE128','format':'Code 128','timestamp':'2026-12-23T11:00:00','label':null,'isFavorite':true},
      {'id':'3','type':'Scan','content':'HELLO-SCAN','format':null,'timestamp':'2026-12-23T12:00:00','label':null,'isFavorite':false},
    ];
    SharedPreferences.setMockInitialValues({
      'smartscan_history': jsonEncode(history),
      'in_app_review_requested': true,
    });
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in [
      'plugins.flutter.io/path_provider',
      'dev.fluttercommunity.plus/share',
      'plugins.flutter.io/url_launcher',
      'plugins.flutter.io/image_picker',
      'miguelruivo.flutter.plugins.filepicker',
      'com.tekartik.sqflite',
      'plugins.flutter.io/google_mobile_ads',
      'plugins.flutter.io/google_mobile_ads/ump',
      'dev.steenbakker.mobile_scanner/scanner/deviceOrientation',
      'dev.steenbakker.mobile_scanner/scanner/method',
      'dev.steenbakker.mobile_scanner/scanner/event',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), (call) async {
        if (call.method.contains('Directory') || call.method.contains('directory')) return '/tmp';
        if (call.method == 'canLaunch' || call.method == 'launch') return true;
        return null;
      });
    }
  });
  tearDown(() {
    AdsService.showTestBanner = false;
    AdsService.privacyOptionsRequiredOverride = null;
  });

  testWidgets('tabs + banner placement + screenshots with test ad', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    // Scanner: banner hidden by design.
    expect(find.byKey(const Key('test_ad_banner')), findsNothing,
        reason: 'banner must be hidden on scanner');
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-01-scanner-no-banner.png'));
    for (final entry in {
      'QR':'ads-02-qr-banner.png',
      'Barcode':'ads-03-barcode-banner.png',
      'Batch':'ads-04-batch-banner.png',
      'History':'ads-05-history-banner.png',
    }.entries) {
      await _tapText(tester, entry.key, last: true);
      expect(find.byKey(const Key('test_ad_banner')), findsOneWidget,
          reason: 'banner visible on ${entry.key}');
      expect(find.text('Test Ad • إعلان اختباري'), findsOneWidget);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/${entry.value}'));
    }
    // Back to scanner hides it again.
    await _tapText(tester, 'Scanner', last: true);
    expect(find.byKey(const Key('test_ad_banner')), findsNothing);
  });

  testWidgets('settings: dark mode, language, privacy options', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    await tester.tap(find.byIcon(Icons.settings).first);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('Privacy options'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-06-settings.png'));
    // Dark mode toggle on/off.
    await tester.tap(find.byType(Switch).first);
    await tester.pump(); await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-07-settings-dark.png'));
    await tester.tap(find.byType(Switch).first);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 400));
    // Privacy options tap (mocked channel; must not crash).
    await _tapText(tester, 'Privacy options');
    // Language dropdown -> Arabic -> back via dropdown values.
    await tester.tap(find.byType(DropdownButton<String>).first);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 500));
    await _tapText(tester, 'العربية', last: true);
    expect(find.text('الإعدادات'), findsWidgets);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-08-settings-arabic.png'));
  });

  testWidgets('QR: 9 templates, colors, eyes, formats, logo, export sheet', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    await _tapText(tester, 'QR', last: true);
    // Type first while the URL field is near the top.
    for (var i=0;i<10 && find.byType(TextField).evaluate().isEmpty;i++) {
      await tester.dragFrom(const Offset(180, 560), const Offset(0, -260));
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.ensureVisible(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'https://example.com');
    await tester.pump(const Duration(milliseconds: 300));
    for (var i=0;i<10;i++) {
      await tester.dragFrom(const Offset(180, 500), const Offset(0, 300));
      await tester.pump(const Duration(milliseconds: 200));
    }
    for (final t in ['URL','Text','Wi-Fi','Contact','Email','Location','SMS','Event','Crypto']) {
      await _scrollTap(tester, find.widgetWithText(ChoiceChip, t));
      final chip = tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, t).first);
      expect(chip.selected, isTrue, reason: t);
      // scroll back to top
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 900));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await _scrollTap(tester, find.widgetWithText(ChoiceChip, 'URL'));
    // Design section: eye shapes + download formats + pick logo button exists/enabled.
    await _scrollTap(tester, find.widgetWithText(ChoiceChip, 'Round Eyes'));
    await _scrollTap(tester, find.widgetWithText(ChoiceChip, 'Square Eyes'));
    for (final f in ['PNG','JPEG','PDF','SVG']) {
      await _scrollTap(tester, find.widgetWithText(ChoiceChip, f));
    }
    await _scrollTap(tester, find.text('Pick Logo'));
    await tester.pump(const Duration(milliseconds: 600));
    // Export button opens/handles export without crash.
    final exportBtn = find.textContaining('Export (');
    expect(exportBtn, findsOneWidget);
    await tester.tap(exportBtn);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 800));
  });

  testWidgets('Barcode: 11 formats, example, clear, export sheet options', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    await _tapText(tester, 'Barcode', last: true);
    for (final f in ['Code 128','EAN-13','EAN-8','UPC-A','UPC-E','Code 39','Code 93','ITF','DataMatrix','PDF417','Aztec']) {
      await _scrollTap(tester, find.widgetWithText(ChoiceChip, f));
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, f).first).selected, isTrue, reason: f);
      await _scrollTap(tester, find.textContaining('Use example'));
      // clear via suffix icon if present
      final clear = find.byIcon(Icons.clear);
      if (clear.evaluate().isNotEmpty) {
        await tester.tap(clear.first, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 900));
      await tester.pump(const Duration(milliseconds: 300));
    }
    await _tapText(tester, 'Code 128');
    await _scrollTap(tester, find.textContaining('Use example'));
    await tester.tap(find.text('Export').last);
    await tester.pump(); await tester.pump(const Duration(milliseconds: 700));
    // Export sheet choices visible (share/save variants).
    expect(find.textContaining('PNG'), findsWidgets);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-09-barcode-export-sheet.png'));
    // Dismiss sheet without choosing (tap barrier top).
    await tester.tapAt(const Offset(180, 60));
    await tester.pump(); await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('Batch: source modes, file/template buttons, format dropdown', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    await _tapText(tester, 'Batch', last: true);
    expect(find.text('From file'), findsOneWidget);
    await _tapText(tester, 'Sequential SKU');
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-10-batch-sku-banner.png'));
    await _tapText(tester, 'From file');
    // Select file (mocked picker returns null) and template (mocked share).
    await _scrollTap(tester, find.textContaining('Select'));
    await tester.pump(const Duration(milliseconds: 600));
    await _scrollTap(tester, find.text('Get CSV template'));
    await tester.pump(const Duration(milliseconds: 800));
    // Format dropdown opens.
    final dropdowns = find.byType(DropdownButton<String>);
    if (dropdowns.evaluate().isNotEmpty) {
      await tester.ensureVisible(dropdowns.first);
      await tester.tap(dropdowns.first, warnIfMissed: false);
      await tester.pump(); await tester.pump(const Duration(milliseconds: 500));
      await tester.tapAt(const Offset(180, 60));
      await tester.pump(const Duration(milliseconds: 400));
    }
    // Generate button present (disabled with no rows is correct).
    expect(find.textContaining('Generate'), findsWidgets);
  });

  testWidgets('History: search, filters, favorite, item dialog, selection, clear dialog', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    await _tapText(tester, 'History', last: true);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('My site'), findsOneWidget);
    for (final f in ['All','Favorites','QR Code','Barcode','Scanned']) {
      final chip = find.widgetWithText(ChoiceChip, f);
      if (chip.evaluate().isNotEmpty) {
        await tester.tap(chip.first, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 350));
      }
    }
    await _tapText(tester, 'All');
    // Search + clear.
    await tester.enterText(find.byType(TextField).first, 'CODE');
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('CODE128'), findsWidgets);
    await tester.tap(find.byIcon(Icons.close).first);
    await tester.pump(const Duration(milliseconds: 400));
    // Favorite toggle.
    final star = find.byIcon(Icons.star_border);
    if (star.evaluate().isNotEmpty) {
      await tester.tap(star.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 400));
    }
    // Open item dialog, copy/share/rename/close buttons present.
    await _tapText(tester, 'My site');
    await tester.pump(const Duration(milliseconds: 600));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-11-history-item.png'));
    for (final label in ['Copy','Share','Rename']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await _tapText(tester, 'Copy', last: true);
    await tester.pump(const Duration(milliseconds: 500));
    await _tapText(tester, 'Close', last: true);
    await tester.pump(const Duration(milliseconds: 500));
    // Long press selection then clear selection.
    await tester.longPress(find.text('My site'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Checkbox), findsWidgets);
  });

  testWidgets('Scanner controls present; inventory toggle; no banner', (tester) async {
    _phone(tester);
    await _pumpApp(tester);
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const Key('test_ad_banner')), findsNothing);
    // Top controls / gallery / switch / inventory labels or icons exist
    // (camera itself is unavailable in widget tests).
    final icons = find.byType(Icon);
    expect(icons, findsWidgets);
    // Tap every enabled IconButton that is not settings, ensure no crash.
    final buttons = find.byType(IconButton);
    final count = buttons.evaluate().length;
    for (var i=0;i<count;i++) {
      final b = find.byType(IconButton).at(i);
      if (b.evaluate().isEmpty) continue;
      final widget = tester.widget<IconButton>(b);
      if (widget.onPressed == null) continue;
      await tester.tap(b, warnIfMissed: false);
      await tester.pump(); await tester.pump(const Duration(milliseconds: 350));
      // Close any sheet/dialog opened.
      if (find.byType(BottomSheet).evaluate().isNotEmpty || find.byType(AlertDialog).evaluate().isNotEmpty) {
        await tester.tapAt(const Offset(180, 60));
        await tester.pump(const Duration(milliseconds: 400));
      }
      if (find.text('Settings').evaluate().isNotEmpty) {
        await tester.pageBack();
        await tester.pump(const Duration(milliseconds: 400));
      }
    }
  });

  testWidgets('test interstitial preview (mock, never clicked)', (tester) async {
    _phone(tester);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Roboto'),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(child: Column(children: [
          const Align(alignment: Alignment.topRight, child: Padding(
            padding: EdgeInsets.all(16),
            child: Icon(Icons.close, color: Colors.white))),
          const Spacer(),
          Container(
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(color: const Color(0xFFFFF3CD), borderRadius: BorderRadius.circular(20)),
            child: const Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Test Ad', style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
              SizedBox(height: 12),
              Text('إعلان بيني اختباري\nيظهر بعد إتمام التصدير أو Batch\nبحد أقصى مرة كل 3 دقائق', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontFamilyFallback: ['NotoSansArabic'])),
            ]),
          ),
          const Spacer(),
        ])),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/ads-12-test-interstitial.png'));
  });
}
