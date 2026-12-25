// Smoke test du vrai widget racine de l'application.
//
// L'ancien test référençait `SmartScanApp`, qui n'existe pas : le widget
// racine défini dans lib/main.dart est `ScanViewProApp`, et il exige les
// providers LocaleProvider et ThemeProvider au-dessus de lui, comme dans
// main(). Ce test reproduit donc exactement cet arbre d'entrée.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smartscan_app/main.dart';
import 'package:smartscan_app/providers/locale_provider.dart';
import 'package:smartscan_app/providers/theme_provider.dart';
import 'package:smartscan_app/screens/home_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // Les providers lisent SharedPreferences dès leur construction :
    // on fournit un stockage en mémoire vide pour le test.
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ScanViewProApp builds successfully smoke test',
      (WidgetTester tester) async {
    // Taille d'écran de téléphone pour éviter les débordements de layout
    // liés à la petite surface par défaut des tests.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => LocaleProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: const ScanViewProApp(),
      ),
    );
    await tester.pump();

    // L'application démarre : MaterialApp est construit et l'écran
    // d'accueil (navigation principale) est affiché.
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
