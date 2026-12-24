import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/locale_provider.dart';
import '../utils/export_helper.dart';
import '../utils/history_manager.dart';
import '../utils/localization.dart';
import '../utils/security_helper.dart';
import '../widgets/default_code_preview.dart';

/// Barcode generator (1.3.0): sticky preview + fixed export bar, live
/// validation with friendly localized errors and computed check digits,
/// input preserved across format switches, honest exports (PNG / real JPEG
/// / vector SVG / PDF label) with meaningful file names.
class BarcodeGeneratorScreen extends StatefulWidget {
  const BarcodeGeneratorScreen({super.key});

  @override
  State<BarcodeGeneratorScreen> createState() => _BarcodeGeneratorScreenState();
}

class _BarcodeType {
  const _BarcodeType({
    required this.name,
    required this.barcode,
    required this.example,
    required this.numericOnly,
    required this.requirementKey,
  });

  final String name;
  final Barcode barcode;
  final String example;
  final bool numericOnly;
  final String requirementKey;
}

class _BarcodeGeneratorScreenState extends State<BarcodeGeneratorScreen> {
  final GlobalKey _globalKey = GlobalKey();
  final TextEditingController _dataController = TextEditingController();

  final List<_BarcodeType> _barcodeTypes = [
    _BarcodeType(
      name: 'Code 128',
      barcode: Barcode.code128(),
      example: 'CODE128',
      numericOnly: false,
      requirementKey: 'req_any',
    ),
    _BarcodeType(
      name: 'EAN-13',
      barcode: Barcode.ean13(),
      example: '1234567890128',
      numericOnly: true,
      requirementKey: 'req_ean13',
    ),
    _BarcodeType(
      name: 'EAN-8',
      barcode: Barcode.ean8(),
      example: '12345670',
      numericOnly: true,
      requirementKey: 'req_ean8',
    ),
    _BarcodeType(
      name: 'UPC-A',
      barcode: Barcode.upcA(),
      example: '123456789012',
      numericOnly: true,
      requirementKey: 'req_upca',
    ),
    _BarcodeType(
      name: 'UPC-E',
      barcode: Barcode.upcE(),
      example: '01234565',
      numericOnly: true,
      requirementKey: 'req_upce',
    ),
    _BarcodeType(
      name: 'Code 39',
      barcode: Barcode.code39(),
      example: 'CODE39',
      numericOnly: false,
      requirementKey: 'req_code39',
    ),
    _BarcodeType(
      name: 'Code 93',
      barcode: Barcode.code93(),
      example: 'CODE93',
      numericOnly: false,
      requirementKey: 'req_any',
    ),
    _BarcodeType(
      name: 'ITF',
      barcode: Barcode.itf(),
      example: '12345678',
      numericOnly: true,
      requirementKey: 'req_itf',
    ),
    _BarcodeType(
      name: 'DataMatrix',
      barcode: Barcode.dataMatrix(),
      example: 'DataMatrix Data',
      numericOnly: false,
      requirementKey: 'req_any',
    ),
    _BarcodeType(
      name: 'PDF417',
      barcode: Barcode.pdf417(),
      example: 'PDF417 Data',
      numericOnly: false,
      requirementKey: 'req_any',
    ),
    _BarcodeType(
      name: 'Aztec',
      barcode: Barcode.aztec(),
      example: 'Aztec Data',
      numericOnly: false,
      requirementKey: 'req_any',
    ),
  ];

  late _BarcodeType _selectedType;

  @override
  void initState() {
    super.initState();
    _selectedType = _barcodeTypes.first;
    _dataController.addListener(_onChanged);
  }

  @override
  void dispose() {
    _dataController.removeListener(_onChanged);
    _dataController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  String get _data => _dataController.text.trim();

  // ---------------------------------------------------------------------------
  // Local trilingual strings
  // ---------------------------------------------------------------------------
  static const Map<String, Map<String, String>> _strings = {
    'en': {
      'content_label': '{type} Data',
      'req_any': 'Letters, numbers and symbols are accepted.',
      'req_ean13': 'Digits only, no letters: 12 digits (check digit added for you) or 13 digits.',
      'req_ean8': 'Digits only, no letters: 7 digits (check digit added for you) or 8 digits.',
      'req_upca': 'Digits only, no letters: 11 digits (check digit added for you) or 12 digits.',
      'req_upce': 'Digits only, no letters: 6 to 8 digits.',
      'req_code39': 'UPPERCASE letters only (no lowercase), digits and - . \$ / + % space.',
      'req_itf': 'Digits only, no letters, and an even count (2, 4, 6...).',
      'err_empty': 'Enter the barcode content.',
      'err_length': 'Wrong length for {type}. {req}',
      'err_checksum':
          'Invalid check digit for {type}. Expected last digit: {digit}.',
      'err_characters': 'Some characters cannot be encoded in {type}.',
      'err_numeric': '{type} accepts digits only.',
      'check_digit_hint': 'Check digit {digit} will be added automatically.',
      'preview_hint': 'Type below — the barcode updates live.',
      'example': 'e.g.,',
      'use_example': 'Use example',
    },
    'ar': {
      'content_label': 'بيانات {type}',
      'req_any': 'تُقبل الحروف والأرقام والرموز.',
      'req_ean13': 'أرقام فقط، بلا حروف: 12 رقمًا (نضيف رقم التحقق عنك) أو 13 رقمًا.',
      'req_ean8': 'أرقام فقط، بلا حروف: 7 أرقام (نضيف رقم التحقق عنك) أو 8 أرقام.',
      'req_upca': 'أرقام فقط، بلا حروف: 11 رقمًا (نضيف رقم التحقق عنك) أو 12 رقمًا.',
      'req_upce': 'أرقام فقط، بلا حروف: من 6 إلى 8 أرقام.',
      'req_code39': 'حروف لاتينية كبيرة فقط (لا صغيرة)، وأرقام و - . \$ / + % ومسافة.',
      'req_itf': 'أرقام فقط، بلا حروف، وبعدد زوجي (2، 4، 6...).',
      'err_empty': 'أدخل محتوى الباركود.',
      'err_length': 'طول غير صحيح لـ {type}. {req}',
      'err_checksum': 'رقم التحقق غير صحيح لـ {type}. الرقم الأخير المتوقع: {digit}.',
      'err_characters': 'بعض الأحرف لا يمكن ترميزها في {type}.',
      'err_numeric': '{type} يقبل الأرقام فقط.',
      'check_digit_hint': 'سيُضاف رقم التحقق {digit} تلقائيًا.',
      'preview_hint': 'اكتب بالأسفل — يتحدث الباركود مباشرة.',
      'example': 'مثال:',
      'use_example': 'استعمال المثال',
    },
    'fr': {
      'content_label': 'Données {type}',
      'req_any': 'Lettres, chiffres et symboles acceptés.',
      'req_ean13': 'Chiffres uniquement, pas de lettres : 12 chiffres (clé ajoutée pour vous) ou 13.',
      'req_ean8': 'Chiffres uniquement, pas de lettres : 7 chiffres (clé ajoutée pour vous) ou 8.',
      'req_upca': 'Chiffres uniquement, pas de lettres : 11 chiffres (clé ajoutée pour vous) ou 12.',
      'req_upce': 'Chiffres uniquement, pas de lettres : 6 à 8 chiffres.',
      'req_code39': 'MAJUSCULES uniquement (pas de minuscules), chiffres et - . \$ / + % espace.',
      'req_itf': 'Chiffres uniquement, pas de lettres, en nombre pair (2, 4, 6...).',
      'err_empty': 'Saisissez le contenu du code-barres.',
      'err_length': 'Longueur incorrecte pour {type}. {req}',
      'err_checksum':
          'Clé de contrôle invalide pour {type}. Dernier chiffre attendu : {digit}.',
      'err_characters': 'Certains caractères ne sont pas encodables en {type}.',
      'err_numeric': '{type} n\'accepte que des chiffres.',
      'check_digit_hint': 'La clé de contrôle {digit} sera ajoutée automatiquement.',
      'preview_hint': 'Tapez ci-dessous — le code se met à jour en direct.',
      'example': 'ex. :',
      'use_example': "Utiliser l'exemple",
    },
  };

  String _t(String key, {Map<String, String> params = const {}}) {
    final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    var text = _strings[lang]?[key] ?? _strings['en']?[key] ?? key;
    params.forEach((name, value) {
      text = text.replaceAll('{$name}', value);
    });
    return text;
  }

  // ---------------------------------------------------------------------------
  // Validation
  // ---------------------------------------------------------------------------

  /// GS1 check digit for EAN-13 / EAN-8 / UPC-A payloads (without the
  /// check digit itself).
  static int _gs1CheckDigit(String digits) {
    var sum = 0;
    // Weight alternates 3,1 starting with 3 for the rightmost payload digit.
    for (var i = 0; i < digits.length; i++) {
      final digit = int.parse(digits[digits.length - 1 - i]);
      sum += digit * (i.isEven ? 3 : 1);
    }
    return (10 - (sum % 10)) % 10;
  }

  /// If the current input is a payload missing its check digit, returns the
  /// digit that will be appended; otherwise null.
  int? get _pendingCheckDigit {
    final data = _data;
    if (!RegExp(r'^\d+$').hasMatch(data)) return null;
    switch (_selectedType.name) {
      case 'EAN-13':
        return data.length == 12 ? _gs1CheckDigit(data) : null;
      case 'EAN-8':
        return data.length == 7 ? _gs1CheckDigit(data) : null;
      case 'UPC-A':
        return data.length == 11 ? _gs1CheckDigit(data) : null;
      default:
        return null;
    }
  }

  /// Returns a localized error message, or null when valid.
  String? _validationError() {
    final data = _data;
    if (data.isEmpty) return _t('err_empty');
    if (_selectedType.numericOnly && !RegExp(r'^\d+$').hasMatch(data)) {
      return _t('err_numeric', params: {'type': _selectedType.name});
    }
    try {
      _selectedType.barcode.verify(data);
      return null;
    } on BarcodeException catch (e) {
      final message = e.message.toLowerCase();
      if (message.contains('checksum') || message.contains('check digit')) {
        // Tell the user exactly which last digit is expected.
        final payload = data.substring(0, data.length - 1);
        if (RegExp(r'^\d+$').hasMatch(payload)) {
          return _t('err_checksum', params: {
            'type': _selectedType.name,
            'digit': '${_gs1CheckDigit(payload)}',
          });
        }
      }
      if (message.contains('length') ||
          message.contains('short') ||
          message.contains('long') ||
          message.contains('digit')) {
        return _t('err_length', params: {
          'type': _selectedType.name,
          'req': _t(_selectedType.requirementKey),
        });
      }
      return _t('err_characters', params: {'type': _selectedType.name});
    } catch (_) {
      return _t('err_characters', params: {'type': _selectedType.name});
    }
  }

  bool get _isValid => _validationError() == null;

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  Future<void> _handleExport() async {
    if (!_isValid) return;
    final data = _data;

    // Security check (unchanged behavior).
    final securityResult = SecurityHelper.analyzeContent(data);
    final langCode = mounted
        ? Provider.of<LocaleProvider>(context, listen: false)
            .locale
            .languageCode
        : 'en';
    var exportData = data;
    if (securityResult.level == SecurityLevel.blocked) {
      if (mounted) {
        await SecurityHelper.handleSecurityResult(
          context,
          securityResult,
          langCode: langCode,
        );
      }
      return;
    }
    if (securityResult.level == SecurityLevel.warning && mounted) {
      final proceed = await SecurityHelper.handleSecurityResult(
        context,
        securityResult,
        langCode: langCode,
      );
      if (!proceed) return;
    }
    if (securityResult.level == SecurityLevel.sanitized && mounted) {
      await SecurityHelper.handleSecurityResult(
        context,
        securityResult,
        langCode: langCode,
      );
      exportData = securityResult.sanitizedContent ?? exportData;
      if (exportData != data) {
        _dataController.text = exportData;
      }
    }
    if (!mounted) return;

    // Vector SVG straight from the barcode recipe, when encodable.
    String? svgContent;
    try {
      svgContent = _selectedType.barcode.toSvg(
        exportData,
        width: 600,
        height: 240,
      );
    } catch (_) {
      svgContent = null;
    }

    final fileName = ExportHelper.meaningfulName(
      prefix: 'barcode_${_selectedType.name.toLowerCase().replaceAll(' ', '_')}',
      hint: exportData,
    );

    final exported = await ExportHelper.showExportDialog(
      context: context,
      boundaryKey: _globalKey,
      fileName: fileName,
      label: '${_selectedType.name}: $exportData',
      contentText: exportData,
      svgContent: svgContent,
    );
    if (!exported) return;

    // History only after a real export; the ads/review hook fires inside
    // ExportHelper only when a file was actually shared/saved.
    await HistoryManager.addHistory(
      HistoryItem(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        type: 'Barcode',
        content: exportData,
        format: _selectedType.name,
        timestamp: DateTime.now(),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final loc = (String key) => AppLocalizations.of(context, key);
    final error = _validationError();
    final isValid = error == null;
    final pendingCheckDigit = _pendingCheckDigit;
    // Reference shapes: DataMatrix/Aztec square, PDF417 wide and short,
    // linear formats wide lines with the content under them.
    final isSquare = ['DataMatrix', 'Aztec'].contains(_selectedType.name);
    final previewHeight =
        isSquare ? 210.0 : (_selectedType.name == 'PDF417' ? 110.0 : 150.0);
    final previewWidth = isSquare ? 210.0 : double.infinity;

    return Scaffold(
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: ElevatedButton.icon(
            onPressed: isValid ? _handleExport : null,
            icon: const Icon(Icons.ios_share, size: 22),
            label: Text(
              loc('export'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(double.infinity, 56),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sticky live preview.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Hero(
              tag: 'barcode_preview',
              child: Card(
                elevation: 2,
                shadowColor: Colors.black12,
                margin: EdgeInsets.zero,
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                  side: BorderSide.none,
                ),
                child: Padding(
                  padding: EdgeInsets.zero,
                  child: RepaintBoundary(
                    key: _globalKey,
                    child: Container(
                      // Only a safe quiet-zone margin: the barcode
                      // fills the box, large and fully readable.
                      padding: const EdgeInsets.symmetric(
                        horizontal: 28,
                        vertical: 36,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: isValid
                          ? Center(
                              child: BarcodeWidget(
                              barcode: _selectedType.barcode,
                              data: _data,
                              width: previewWidth,
                              height: previewHeight,
                              style: const TextStyle(
                                color: Colors.black,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 2,
                              ),
                              errorBuilder: (context, err) => Center(
                                child: Text(
                                  error ?? _t('err_characters', params: {
                                    'type': _selectedType.name,
                                  }),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.redAccent,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              ),
                            )
                          // Never an empty box, and never a substitute QR:
                          // a barcode is lines with digits/letters, unlike
                          // the square QR, so an empty or invalid input
                          // shows a real barcode of this exact format,
                          // built from its valid example (no logo, no app
                          // name). An invalid entry also shows its error.
                          : DefaultBarcodePreview(
                              barcode: _selectedType.barcode,
                              example: _selectedType.example,
                              width: previewWidth,
                              height: previewHeight,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Text(
                  loc('choose_format'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                // Format buttons in a grid under the card, selected one
                // highlighted — same style as the current app.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in _barcodeTypes)
                      SizedBox(
                        width: (MediaQuery.of(context).size.width - 56) / 4,
                        child: ChoiceChip(
                          label: SizedBox(
                            width: double.infinity,
                            child: Text(
                              type.name,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          showCheckmark: false,
                          labelPadding: EdgeInsets.zero,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          selected: _selectedType.name == type.name,
                          // Input is preserved across format switches.
                          onSelected: (selected) {
                            if (selected) {
                              setState(() => _selectedType = type);
                            }
                          },
                          selectedColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.15),
                          side: BorderSide(
                            color: _selectedType.name == type.name
                                ? Theme.of(context).colorScheme.primary
                                : Colors.grey.shade400,
                            width: _selectedType.name == type.name ? 1.6 : 1,
                          ),
                          shape: const StadiumBorder(),
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            color: _selectedType.name == type.name
                                ? Theme.of(context).colorScheme.primary
                                : null,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: _dataController,
                  style: const TextStyle(fontSize: 18, letterSpacing: 1.2),
                  keyboardType: _selectedType.numericOnly
                      ? TextInputType.number
                      : TextInputType.text,
                  inputFormatters: _selectedType.numericOnly
                      ? [FilteringTextInputFormatter.digitsOnly]
                      : null,
                  decoration: InputDecoration(
                    labelText: _t('content_label', params: {'type': _selectedType.name}),
                    hintText: '${_t('example')} ${_selectedType.example}',
                    helperText: _t(_selectedType.requirementKey),
                    errorText: _data.isEmpty ? null : error,
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                    prefixIcon: const Icon(Icons.view_week_outlined),
                    suffixIcon: _dataController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            tooltip: loc('clear'),
                            onPressed: () => _dataController.clear(),
                          )
                        : null,
                  ),
                ),
                if (pendingCheckDigit != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline,
                        size: 18,
                        color: Colors.green.shade700,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _t('check_digit_hint', params: {
                            'digit': '$pendingCheckDigit',
                          }),
                          style: TextStyle(
                            color: Colors.green.shade700,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () =>
                        _dataController.text = _selectedType.example,
                    icon: const Icon(Icons.auto_fix_high_outlined, size: 18),
                    label: Text(
                      '${_t('use_example')}: ${_selectedType.example}',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
