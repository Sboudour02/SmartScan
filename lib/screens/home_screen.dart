import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/locale_provider.dart';
import '../providers/theme_provider.dart';
import '../services/ads_service.dart';
import '../utils/localization.dart';
import 'barcode_generator_screen.dart';
import 'batch_generator_screen.dart';
import 'history_screen.dart';
import 'qr_generator_screen.dart';
import 'scanner_screen.dart';

/// Tab order (1.3.0): Scanner first, then QR, Barcode, Batch, History.
/// Settings lives in the app bar, not in the bottom navigation.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String _lastTabKey = 'last_tab_index';
  static const int _tabCount = 5;
  static const int _scannerTab = 0;
  static const int _historyTab = 4;

  int _currentIndex = _scannerTab;
  int _historyRefreshKey = 0;

  @override
  void initState() {
    super.initState();
    _restoreLastTab();
  }

  Future<void> _restoreLastTab() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getInt(_lastTabKey);
    if (!mounted || saved == null) return;
    if (saved < 0 || saved >= _tabCount || saved == _currentIndex) return;
    setState(() {
      _currentIndex = saved;
      if (saved == _historyTab) _historyRefreshKey++;
    });
  }

  Future<void> _selectTab(int index) async {
    if (index != _currentIndex) {
      setState(() {
        _currentIndex = index;
        if (index == _historyTab) _historyRefreshKey++;
      });
    } else if (index == _historyTab) {
      setState(() => _historyRefreshKey++);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastTabKey, index);
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const _SettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    String loc(String key) => AppLocalizations.of(context, key);

    final tabs = <Widget>[
      ScannerScreen(isActive: _currentIndex == _scannerTab),
      const QrGeneratorScreen(),
      const BarcodeGeneratorScreen(),
      const BatchGeneratorScreen(),
      HistoryScreen(refreshKey: _historyRefreshKey),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(loc('app_name')),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: loc('settings'),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(index: _currentIndex, children: tabs),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Banner on QR / Barcode / Batch / History only — never over
          // the scanner camera (tab 0).
          if (_currentIndex != _scannerTab) const AdsBanner(),
          NavigationBar(
            selectedIndex: _currentIndex,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: _selectTab,
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.document_scanner_outlined),
                selectedIcon: const Icon(Icons.document_scanner),
                label: loc('scanner'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.qr_code_2_outlined),
                selectedIcon: const Icon(Icons.qr_code_2),
                label: loc('qr_short'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.view_column_outlined),
                selectedIcon: const Icon(Icons.view_column),
                label: loc('barcode_short'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.batch_prediction_outlined),
                selectedIcon: const Icon(Icons.batch_prediction),
                label: loc('batch_short'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.history_outlined),
                selectedIcon: const Icon(Icons.history),
                label: loc('history'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Settings page opened from the app bar. Appearance, language and the
/// UMP privacy-options entry (shown only when consent requires it).
class _SettingsScreen extends StatefulWidget {
  const _SettingsScreen();

  @override
  State<_SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<_SettingsScreen> {
  bool _privacyOptionsRequired = false;

  @override
  void initState() {
    super.initState();
    _refreshPrivacyOptions();
  }

  Future<void> _refreshPrivacyOptions() async {
    final required = await AdsService.privacyOptionsRequired();
    if (mounted && required != _privacyOptionsRequired) {
      setState(() => _privacyOptionsRequired = required);
    }
  }

  @override
  Widget build(BuildContext context) {
    final localeProvider = Provider.of<LocaleProvider>(context);
    final themeProvider = Provider.of<ThemeProvider>(context);
    String loc(String key) => AppLocalizations.of(context, key);
    final isDark = themeProvider.themeMode == ThemeMode.dark;

    return Scaffold(
      appBar: AppBar(title: Text(loc('settings'))),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SwitchListTile(
              value: isDark,
              onChanged: themeProvider.toggleTheme,
              title: Text(loc('dark_mode')),
              secondary: Icon(isDark ? Icons.dark_mode : Icons.light_mode),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.language),
              title: Text(loc('language')),
              trailing: DropdownButton<String>(
                value: localeProvider.locale.languageCode,
                underline: const SizedBox(),
                items: [
                  _languageItem('en', 'assets/flags/uk.png', 'English'),
                  _languageItem('ar', 'assets/flags/algeria.png', 'العربية'),
                  _languageItem('fr', 'assets/flags/france.png', 'Français'),
                ],
                onChanged: (val) {
                  if (val != null) localeProvider.setLocale(Locale(val));
                },
              ),
            ),
            if (_privacyOptionsRequired) ...[
              const Divider(),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: Text(loc('privacy_options')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => AdsService.showPrivacyOptions(),
              ),
            ],
            const Divider(),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(loc('version')),
              trailing: const Text('1.3.0'),
            ),
          ],
        ),
      ),
    );
  }

  DropdownMenuItem<String> _languageItem(
    String value,
    String flagAsset,
    String label,
  ) {
    return DropdownMenuItem<String>(
      value: value,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(flagAsset, width: 24, height: 24),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}
