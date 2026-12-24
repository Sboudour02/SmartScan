import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartscan_app/providers/locale_provider.dart';
import 'package:smartscan_app/screens/barcode_generator_screen.dart';
import 'package:smartscan_app/screens/batch_generator_screen.dart';
import 'package:smartscan_app/screens/qr_generator_screen.dart';
import 'package:smartscan_app/widgets/default_code_preview.dart';

Widget _app(Widget home) => ChangeNotifierProvider(
      create: (_) => LocaleProvider(),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: 'Roboto'),
        home: Scaffold(body: SafeArea(child: home)),
      ),
    );

Future<void> _loadRealFonts() async {
  final base = '${Platform.environment['HOME']}/workspace/tools/flutter341'
      '/bin/cache/artifacts/material_fonts';
  for (final entry in {
    'Roboto': ['Roboto-Regular.ttf', 'Roboto-Bold.ttf', 'Roboto-Medium.ttf'],
  }.entries) {
    final loader = FontLoader(entry.key);
    for (final file in entry.value) {
      final bytes = await File('$base/$file').readAsBytes();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }
  final icons = FontLoader('MaterialIcons');
  final iconBytes = await File(
    '${Platform.environment['HOME']}/workspace/tools/flutter341/bin/cache/'
    'artifacts/material_fonts/MaterialIcons-Regular.otf',
  ).readAsBytes();
  icons.addFont(Future.value(ByteData.view(iconBytes.buffer)));
  await icons.load();
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}


Future<void> _tapChip(WidgetTester tester, String label) async {
  final chip = find.widgetWithText(ChoiceChip, label);
  for (var i = 0; i < 12 && chip.evaluate().isEmpty; i++) {
    await tester.drag(
        find.byType(ListView).first, const Offset(-220, 0));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  setUpAll(_loadRealFonts);

  testWidgets('QR screen opens on a clean default QR, typing replaces it',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const QrGeneratorScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(DefaultCodePreview), findsOneWidget);
    // Clean QR only: no logo image, no app name under the code.
    expect(
        find.descendant(
            of: find.byType(DefaultCodePreview), matching: find.byType(Image)),
        findsNothing);
    expect(
        find.descendant(
            of: find.byType(DefaultCodePreview),
            matching: find.text('ScanView Pro')),
        findsNothing);
    // Reference style: name in its place — highlighted button below the
    // card and the "URL Data" input label with an e.g. hint.
    final urlChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'URL'));
    expect(urlChip.selected, isTrue);
    expect(find.text('URL Data'), findsOneWidget);
    // Large: fills the box at phone width (360), safe margin only.
    expect(
        tester.widget<DefaultCodePreview>(find.byType(DefaultCodePreview)).size,
        greaterThanOrEqualTo(270));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/default-qr-screen.png'),
    );
    await tester.enterText(
        find.byType(TextFormField).first, 'https://example.com');
    await tester.pumpAndSettle();
    expect(find.byType(DefaultCodePreview), findsNothing);
  });

  testWidgets('every QR template: default QR + plain guide, never empty',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const QrGeneratorScreen()));
    await tester.pumpAndSettle();
    for (final template in [
      'URL', 'Text', 'Wi-Fi', 'Contact', 'Email', 'Location', 'SMS', 'Event',
      'Crypto',
    ]) {
      await _tapChip(tester, template);
      expect(find.byType(DefaultCodePreview), findsOneWidget,
          reason: '$template must show the default QR, never an empty box');
      expect(find.byIcon(Icons.info_outline), findsOneWidget,
          reason: '$template must show its plain-language guide');
      final chip = tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, template));
      expect(chip.selected, isTrue,
          reason: '$template button must be highlighted');
    }
  });

  testWidgets('Barcode screen opens on its own format example, typing replaces it',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const BarcodeGeneratorScreen()));
    await tester.pumpAndSettle();
    // A barcode is not a QR: the default is a real Code 128 barcode.
    expect(find.byType(DefaultBarcodePreview), findsOneWidget);
    expect(find.byType(DefaultCodePreview), findsNothing);
    expect(find.text('ScanView Pro'), findsNothing);
    final codeChip = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Code 128'));
    expect(codeChip.selected, isTrue);
    expect(find.text('Code 128 Data'), findsOneWidget);
    // Large: full box width and tall bars at phone width.
    final barcodeBox = tester.getSize(find.byType(DefaultBarcodePreview));
    expect(barcodeBox.width, greaterThanOrEqualTo(270));
    expect(
        tester
            .widget<DefaultBarcodePreview>(find.byType(DefaultBarcodePreview))
            .height,
        150);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/default-barcode-screen.png'),
    );
    await tester.enterText(find.byType(TextFormField).first, 'HELLO123');
    await tester.pumpAndSettle();
    expect(find.byType(DefaultBarcodePreview), findsNothing);
  });

  testWidgets(
      'every barcode format: own-format example + plain rule + working example',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const BarcodeGeneratorScreen()));
    await tester.pumpAndSettle();
    const expected = {
      'Code 128': ('CODE 128', 'CODE128'),
      'EAN-13': ('EAN 13', '1234567890128'),
      'EAN-8': ('EAN 8', '12345670'),
      'UPC-A': ('UPC A', '123456789012'),
      'UPC-E': ('UPC E', '01234565'),
      'Code 39': ('CODE 39', 'CODE39'),
      'Code 93': ('CODE 93', 'CODE93'),
      'ITF': ('ITF', '12345678'),
      'DataMatrix': ('Data Matrix', 'DataMatrix Data'),
      'PDF417': ('PDF417', 'PDF417 Data'),
      'Aztec': ('Aztec', 'Aztec Data'),
    };
    for (final format in expected.keys) {
      await _tapChip(tester, format);
      // Empty input: a real barcode of this exact format from its valid
      // example — never a substitute QR, never an empty box.
      expect(find.byType(DefaultBarcodePreview), findsOneWidget,
          reason: '$format empty state');
      expect(find.byType(DefaultCodePreview), findsNothing,
          reason: '$format must not show a QR');
      final preview = tester
          .widget<DefaultBarcodePreview>(find.byType(DefaultBarcodePreview));
      expect(preview.barcode.name, expected[format]!.$1,
          reason: '$format preview barcode type');
      expect(preview.example, expected[format]!.$2,
          reason: '$format preview example');
      final chip =
          tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, format));
      expect(chip.selected, isTrue,
          reason: '$format button must be highlighted');
      expect(find.text('$format Data'), findsOneWidget,
          reason: '$format name in the input label');
      // Reference shapes: square DataMatrix/Aztec, wide PDF417, wide lines.
      expect(
          preview.height,
          (format == 'DataMatrix' || format == 'Aztec')
              ? 210
              : (format == 'PDF417' ? 110 : 150),
          reason: '$format preview shape');
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
            'goldens/barcode-${format.toLowerCase().replaceAll(' ', '-')}.png'),
      );
      // The ready example must always produce a real barcode.
      final example = find.textContaining('Use example');
      await tester.ensureVisible(example);
      await tester.tap(example);
      await tester.pumpAndSettle();
      expect(find.byType(DefaultBarcodePreview), findsNothing,
          reason: '$format example must render its barcode');
      await tester.enterText(find.byType(TextFormField).first, '');
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Batch default: QR Code named, barcode format own barcode named',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const BatchGeneratorScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(DefaultCodePreview), findsOneWidget);
    expect(find.text('QR Code'), findsWidgets);
    expect(find.text('ScanView Pro'), findsNothing);
    expect(
        tester.widget<DefaultCodePreview>(find.byType(DefaultCodePreview)).size,
        greaterThanOrEqualTo(270));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/default-batch-qr.png'),
    );
    // Switch the batch format to EAN-13: its own barcode, never a QR.
    final dropdown = find.byType(DropdownButton<String>);
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('EAN-13').last);
    await tester.pumpAndSettle();
    expect(find.byType(DefaultCodePreview), findsNothing);
    expect(find.byType(DefaultBarcodePreview), findsOneWidget);
    final preview = tester
        .widget<DefaultBarcodePreview>(find.byType(DefaultBarcodePreview));
    expect(preview.barcode.name, 'EAN 13');
    expect(preview.example, '1234567890128');
    expect(preview.height, 150);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/default-batch-ean13.png'),
    );
  });
}
