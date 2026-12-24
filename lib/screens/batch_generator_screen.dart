import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:barcode_widget/barcode_widget.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../utils/export_helper.dart';
import '../utils/localization.dart';
import '../widgets/default_code_preview.dart';

/// Batch generation (1.3.0):
/// - pick a sheet (Excel) and the code/name columns (CSV & Excel)
/// - optional header-row skipping (auto-detected for name,code templates)
/// - pre-validation with an invalid-row report; bad rows are skipped,
///   never abort the whole batch
/// - progress + cancel during generation
/// - shareable CSV template
/// - outputs: ZIP of PNGs (+ index.csv) and/or A4 label-grid PDF with the
///   name under each code, shared together
/// - sequential SKU generation without a file
class BatchGeneratorScreen extends StatefulWidget {
  const BatchGeneratorScreen({super.key});

  @override
  State<BatchGeneratorScreen> createState() => _BatchGeneratorScreenState();
}

class _BatchRow {
  const _BatchRow({
    required this.rowNumber,
    required this.name,
    required this.code,
  });

  final int rowNumber;
  final String name;
  final String code;
}

class _InvalidRow {
  const _InvalidRow({
    required this.rowNumber,
    required this.value,
    required this.reasonKey,
  });

  final int rowNumber;
  final String value;
  final String reasonKey;
}

enum _SourceMode { file, sku }

class _BatchGeneratorScreenState extends State<BatchGeneratorScreen> {
  static const int _maxRows = 1000;

  _SourceMode _mode = _SourceMode.file;

  // File source
  String? _fileName;
  Excel? _excel;
  List<String> _sheetNames = [];
  String? _selectedSheet;
  List<List<String>> _table = [];
  int _codeColumn = 0;
  int _nameColumn = -1; // -1 = no name column, use the code as the label
  bool _skipHeader = false;

  // SKU source
  final _skuPrefixController = TextEditingController(text: 'SKU-');
  final _skuStartController = TextEditingController(text: '1');
  final _skuCountController = TextEditingController(text: '50');
  final _skuDigitsController = TextEditingController(text: '4');

  String _selectedFormat = 'QR Code';
  final List<String> _formats = [
    'QR Code',
    'Code 128',
    'EAN-13',
    'EAN-8',
    'UPC-A',
    'UPC-E',
    'Code 39',
    'ITF',
  ];

  bool _outputZip = true;
  bool _outputLabelsPdf = true;

  List<_BatchRow> _validRows = [];
  List<_InvalidRow> _invalidRows = [];
  int _emptySkipped = 0;

  bool _isProcessing = false;
  bool _cancelRequested = false;
  double _progress = 0;
  int _processedCount = 0;
  String _statusMessage = '';
  List<({Uint8List bytes, String fileName})> _lastOutputs = [];

  Barcode _barcodeFor(String format) {
    switch (format) {
      case 'Code 128':
        return Barcode.code128();
      case 'EAN-13':
        return Barcode.ean13();
      case 'EAN-8':
        return Barcode.ean8();
      case 'UPC-A':
        return Barcode.upcA();
      case 'UPC-E':
        return Barcode.upcE();
      case 'Code 39':
        return Barcode.code39();
      case 'ITF':
        return Barcode.itf();
      default:
        return Barcode.code128();
    }
  }

  /// A valid example payload per batch barcode format, for the default
  /// preview before any file is loaded.
  String _exampleFor(String format) {
    switch (format) {
      case 'EAN-13':
        return '1234567890128';
      case 'EAN-8':
        return '12345670';
      case 'UPC-A':
        return '123456789012';
      case 'UPC-E':
        return '01234565';
      case 'Code 39':
        return 'CODE39';
      case 'ITF':
        return '12345678';
      default:
        return 'CODE128';
    }
  }

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _skuPrefixController,
      _skuStartController,
      _skuCountController,
      _skuDigitsController,
    ]) {
      controller.addListener(_recompute);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _skuPrefixController,
      _skuStartController,
      _skuCountController,
      _skuDigitsController,
    ]) {
      controller.removeListener(_recompute);
      controller.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Local trilingual strings
  // ---------------------------------------------------------------------------
  static const Map<String, Map<String, String>> _strings = {
    'en': {
      'source_file': 'From file',
      'source_sku': 'Sequential SKU',
      'get_template': 'Get CSV template',
      'sheet': 'Sheet',
      'code_column': 'Code column',
      'name_column': 'Name column (label)',
      'no_name_column': 'None — use code as name',
      'skip_header': 'First row is a header (skip it)',
      'column': 'Column',
      'sku_prefix': 'Prefix',
      'sku_start': 'Start number',
      'sku_count': 'How many',
      'sku_digits': 'Digits (zero-padded)',
      'sku_preview': 'Will generate {first} … {last}',
      'sku_invalid': 'Enter a valid start, count (1–1000) and digits (1–10).',
      'valid_rows': '{count} valid rows ready',
      'invalid_rows': '{count} invalid rows will be skipped',
      'empty_skipped': '{count} empty rows skipped',
      'invalid_report': 'Invalid rows report',
      'row': 'Row',
      'reason_empty_code': 'Empty code',
      'reason_invalid_format': 'Not valid for the selected format',
      'reason_too_long': 'Too long to encode',
      'reason_too_many': 'Over the 1000-row limit',
      'copy_report': 'Copy report',
      'report_copied': 'Report copied',
      'outputs': 'Outputs',
      'output_zip': 'ZIP of PNG images (+ index.csv)',
      'output_pdf': 'A4 labels PDF (name under each code)',
      'choose_output': 'Choose at least one output.',
      'generate_share': 'Generate & share',
      'share_again': 'Share again',
      'cancel_generation': 'Cancel',
      'generating': 'Generating {done} / {total}…',
      'building_outputs': 'Building ZIP / PDF…',
      'done_status': 'Done: {count} codes generated, {skipped} skipped.',
      'cancelled_status': 'Cancelled after {count} codes. Nothing was shared.',
      'error_reading': 'Could not read this file. Use .csv or .xlsx.',
      'no_data_yet': 'Choose a CSV or Excel file to begin.',
      'labels_title': 'Labels',
    },
    'ar': {
      'source_file': 'من ملف',
      'source_sku': 'SKU تسلسلي',
      'get_template': 'الحصول على قالب CSV',
      'sheet': 'الورقة',
      'code_column': 'عمود الكود',
      'name_column': 'عمود الاسم (الملصق)',
      'no_name_column': 'بدون — استعمل الكود كاسم',
      'skip_header': 'السطر الأول عنوان (تخطَّه)',
      'column': 'عمود',
      'sku_prefix': 'البادئة',
      'sku_start': 'رقم البداية',
      'sku_count': 'العدد',
      'sku_digits': 'الخانات (أصفار بادئة)',
      'sku_preview': 'سيُولَّد {first} … {last}',
      'sku_invalid': 'أدخل بداية وعددًا (1–1000) وخانات (1–10) صحيحة.',
      'valid_rows': '{count} صف صالح جاهز',
      'invalid_rows': '{count} صف فاسد سيُتخطى',
      'empty_skipped': 'تُخطي {count} صف فارغ',
      'invalid_report': 'تقرير الصفوف الفاسدة',
      'row': 'صف',
      'reason_empty_code': 'كود فارغ',
      'reason_invalid_format': 'غير صالح للصيغة المختارة',
      'reason_too_long': 'طويل جدًا للترميز',
      'reason_too_many': 'فوق حد 1000 صف',
      'copy_report': 'نسخ التقرير',
      'report_copied': 'نُسخ التقرير',
      'outputs': 'المخرجات',
      'output_zip': 'ZIP بصور PNG (+ index.csv)',
      'output_pdf': 'PDF ملصقات A4 (الاسم تحت كل كود)',
      'choose_output': 'اختر مخرجًا واحدًا على الأقل.',
      'generate_share': 'توليد ومشاركة',
      'share_again': 'مشاركة مجددًا',
      'cancel_generation': 'إلغاء',
      'generating': 'جارٍ التوليد {done} / {total}…',
      'building_outputs': 'جارٍ بناء ZIP / PDF…',
      'done_status': 'تم: وُلّد {count} كودًا وتُخطي {skipped}.',
      'cancelled_status': 'أُلغي بعد {count} كودًا. لم يُشارك شيء.',
      'error_reading': 'تعذّرت قراءة هذا الملف. استعمل .csv أو .xlsx.',
      'no_data_yet': 'اختر ملف CSV أو Excel للبدء.',
      'labels_title': 'ملصقات',
    },
    'fr': {
      'source_file': 'Depuis un fichier',
      'source_sku': 'SKU séquentiel',
      'get_template': 'Obtenir le modèle CSV',
      'sheet': 'Feuille',
      'code_column': 'Colonne du code',
      'name_column': 'Colonne du nom (étiquette)',
      'no_name_column': 'Aucune — utiliser le code comme nom',
      'skip_header': 'La première ligne est un en-tête (ignorer)',
      'column': 'Colonne',
      'sku_prefix': 'Préfixe',
      'sku_start': 'Numéro de départ',
      'sku_count': 'Quantité',
      'sku_digits': 'Chiffres (zéros devant)',
      'sku_preview': 'Générera {first} … {last}',
      'sku_invalid': 'Saisissez un départ, une quantité (1–1000) et des chiffres (1–10) valides.',
      'valid_rows': '{count} lignes valides prêtes',
      'invalid_rows': '{count} lignes invalides seront ignorées',
      'empty_skipped': '{count} lignes vides ignorées',
      'invalid_report': 'Rapport des lignes invalides',
      'row': 'Ligne',
      'reason_empty_code': 'Code vide',
      'reason_invalid_format': 'Invalide pour le format choisi',
      'reason_too_long': 'Trop long à encoder',
      'reason_too_many': 'Au-delà de la limite de 1000 lignes',
      'copy_report': 'Copier le rapport',
      'report_copied': 'Rapport copié',
      'outputs': 'Sorties',
      'output_zip': 'ZIP des images PNG (+ index.csv)',
      'output_pdf': 'PDF étiquettes A4 (nom sous chaque code)',
      'choose_output': 'Choisissez au moins une sortie.',
      'generate_share': 'Générer et partager',
      'share_again': 'Partager à nouveau',
      'cancel_generation': 'Annuler',
      'generating': 'Génération {done} / {total}…',
      'building_outputs': 'Création du ZIP / PDF…',
      'done_status': 'Terminé : {count} codes générés, {skipped} ignorés.',
      'cancelled_status': 'Annulé après {count} codes. Rien n\'a été partagé.',
      'error_reading': 'Impossible de lire ce fichier. Utilisez .csv ou .xlsx.',
      'no_data_yet': 'Choisissez un fichier CSV ou Excel pour commencer.',
      'labels_title': 'Étiquettes',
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
  // File loading
  // ---------------------------------------------------------------------------

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx'],
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if (file.path == null) return;

    try {
      final ext = file.extension?.toLowerCase();
      if (ext == 'csv') {
        final raw = await File(file.path!).readAsString();
        final content = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
        // skipEmptyLines: false keeps row numbers truthful for the report.
        final rows = Csv(skipEmptyLines: false).decode(content);
        _excel = null;
        _sheetNames = [];
        _selectedSheet = null;
        _table = rows
            .map((row) => row.map((cell) => cell?.toString() ?? '').toList())
            .toList();
      } else {
        final bytes = await File(file.path!).readAsBytes();
        _excel = Excel.decodeBytes(bytes);
        _sheetNames = _excel!.tables.keys.toList();
        _selectedSheet = _sheetNames.isNotEmpty ? _sheetNames.first : null;
        _table = _selectedSheet == null
            ? []
            : _sheetToTable(_excel!.tables[_selectedSheet!]!);
      }

      setState(() {
        _fileName = file.name;
        _mode = _SourceMode.file;
        _autoDetectColumns();
      });
      _recompute();
    } catch (e) {
      debugPrint('Batch file read failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_t('error_reading'))),
        );
      }
    }
  }

  List<List<String>> _sheetToTable(Sheet sheet) {
    final table = <List<String>>[];
    for (var r = 0; r < sheet.maxRows; r++) {
      final row = sheet.row(r);
      table.add([
        for (var c = 0; c < sheet.maxColumns; c++)
          c < row.length ? _cellToString(row[c]?.value) : '',
      ]);
    }
    return table;
  }

  /// Excel cells are typed: a numeric EAN must become "1234567890128",
  /// never "1234567890128.0".
  String _cellToString(CellValue? value) {
    if (value == null) return '';
    switch (value) {
      case IntCellValue():
        return value.value.toString();
      case DoubleCellValue():
        final number = value.value;
        if (number == number.roundToDouble() && number.abs() < 1e15) {
          return number.toInt().toString();
        }
        return number.toString();
      case TextCellValue():
        return value.value.toString();
      case BoolCellValue():
        return value.value.toString();
      case DateCellValue():
        return '${value.year.toString().padLeft(4, '0')}-'
            '${value.month.toString().padLeft(2, '0')}-'
            '${value.day.toString().padLeft(2, '0')}';
      default:
        return value.toString();
    }
  }

  int get _columnCount {
    var count = 0;
    for (final row in _table) {
      if (row.length > count) count = row.length;
    }
    return count;
  }

  static String _columnLetter(int index) {
    var result = '';
    var value = index;
    do {
      result = String.fromCharCode(65 + (value % 26)) + result;
      value = value ~/ 26 - 1;
    } while (value >= 0);
    return result;
  }

  String _columnLabel(int index) {
    var preview = '';
    for (final row in _table) {
      if (index < row.length && row[index].trim().isNotEmpty) {
        preview = row[index].trim();
        break;
      }
    }
    if (preview.length > 18) preview = '${preview.substring(0, 18)}…';
    final letter = _columnLetter(index);
    return preview.isEmpty
        ? '${_t('column')} $letter'
        : '$letter — $preview';
  }

  /// Recognizes the name,code template (and common header names) so the
  /// right columns and header skipping are pre-selected.
  void _autoDetectColumns() {
    _codeColumn = 0;
    _nameColumn = -1;
    _skipHeader = false;
    if (_table.isEmpty) return;

    const nameHeaders = {'name', 'label', 'title', 'product', 'nom', 'الاسم'};
    const codeHeaders = {
      'code',
      'value',
      'sku',
      'barcode',
      'qr',
      'data',
      'content',
      'الكود',
    };
    final firstRow = _table.first;
    var foundHeader = false;
    for (var i = 0; i < firstRow.length; i++) {
      final cell = firstRow[i].trim().toLowerCase();
      if (nameHeaders.contains(cell)) {
        _nameColumn = i;
        foundHeader = true;
      } else if (codeHeaders.contains(cell)) {
        _codeColumn = i;
        foundHeader = true;
      }
    }
    _skipHeader = foundHeader;
    // With two+ columns and no recognized header, assume name | code is
    // still less likely than code-first; keep code = A, name = none and
    // let the user pick — the preview makes the choice obvious.
  }

  void _onSheetChanged(String? sheetName) {
    if (sheetName == null || _excel == null) return;
    setState(() {
      _selectedSheet = sheetName;
      _table = _sheetToTable(_excel!.tables[sheetName]!);
      _autoDetectColumns();
    });
    _recompute();
  }

  // ---------------------------------------------------------------------------
  // Row derivation + pre-validation
  // ---------------------------------------------------------------------------

  String? _validateCode(String code) {
    if (code.isEmpty) return 'reason_empty_code';
    if (_selectedFormat == 'QR Code') {
      // QR at error-correction M holds roughly 2.3 KB of text.
      if (code.length > 2000) return 'reason_too_long';
      return null;
    }
    try {
      _barcodeFor(_selectedFormat).verify(code);
      return null;
    } catch (_) {
      return 'reason_invalid_format';
    }
  }

  void _recompute() {
    final valid = <_BatchRow>[];
    final invalid = <_InvalidRow>[];
    var emptySkipped = 0;

    void addRow(int rowNumber, String name, String code) {
      final reason = _validateCode(code);
      if (reason != null) {
        invalid.add(
          _InvalidRow(rowNumber: rowNumber, value: code, reasonKey: reason),
        );
      } else if (valid.length >= _maxRows) {
        invalid.add(
          _InvalidRow(
            rowNumber: rowNumber,
            value: code,
            reasonKey: 'reason_too_many',
          ),
        );
      } else {
        valid.add(
          _BatchRow(
            rowNumber: rowNumber,
            name: name.trim().isEmpty ? code : name.trim(),
            code: code,
          ),
        );
      }
    }

    if (_mode == _SourceMode.sku) {
      final skus = _skuValues();
      if (skus != null) {
        for (var i = 0; i < skus.length; i++) {
          addRow(i + 1, skus[i], skus[i]);
        }
      }
    } else {
      for (var r = 0; r < _table.length; r++) {
        if (r == 0 && _skipHeader) continue;
        final row = _table[r];
        String cell(int column) =>
            (column >= 0 && column < row.length) ? row[column].trim() : '';
        final code = cell(_codeColumn);
        final name = _nameColumn >= 0 ? cell(_nameColumn) : '';
        if (code.isEmpty && name.isEmpty) {
          emptySkipped++;
          continue;
        }
        addRow(r + 1, name, code);
      }
    }

    if (!mounted) return;
    setState(() {
      _validRows = valid;
      _invalidRows = invalid;
      _emptySkipped = emptySkipped;
    });
  }

  /// Sequential SKU values, or null when the inputs are invalid.
  List<String>? _skuValues() {
    final start = int.tryParse(_skuStartController.text.trim());
    final count = int.tryParse(_skuCountController.text.trim());
    final digits = int.tryParse(_skuDigitsController.text.trim());
    if (start == null || count == null || digits == null) return null;
    if (start < 0 || count < 1 || count > _maxRows) return null;
    if (digits < 1 || digits > 10) return null;
    final prefix = _skuPrefixController.text;
    return [
      for (var i = 0; i < count; i++)
        '$prefix${(start + i).toString().padLeft(digits, '0')}',
    ];
  }

  // ---------------------------------------------------------------------------
  // Image generation
  // ---------------------------------------------------------------------------

  Future<Uint8List> _generateQrImage(String data) async {
    const imageSize = 512.0;
    const quietZone = 32.0; // scanners need the white border
    final painter = QrPainter(
      data: data,
      version: QrVersions.auto,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      eyeStyle: const QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: Color(0xFF000000),
      ),
      dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: Color(0xFF000000),
      ),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, imageSize, imageSize),
      Paint()..color = Colors.white,
    );
    canvas.save();
    canvas.translate(quietZone, quietZone);
    painter.paint(
      canvas,
      const Size(imageSize - quietZone * 2, imageSize - quietZone * 2),
    );
    canvas.restore();
    final picture = recorder.endRecording();
    final image = await picture.toImage(imageSize.toInt(), imageSize.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  Future<Uint8List> _generateBarcodeImage(String data, Barcode type) async {
    const imageWidth = 640.0;
    const imageHeight = 400.0;
    const barcodeWidth = 560.0;
    const barcodeHeight = 260.0;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, imageWidth, imageHeight),
      Paint()..color = Colors.white,
    );

    final recipe = type.make(
      data,
      width: barcodeWidth,
      height: barcodeHeight,
      drawText: true,
      fontHeight: 44,
      textPadding: 14,
    );
    final barPaint = Paint()..color = Colors.black;
    const dx = (imageWidth - barcodeWidth) / 2;
    const dy = (imageHeight - barcodeHeight) / 2;

    for (final element in recipe) {
      if (element is BarcodeBar && element.black) {
        canvas.drawRect(
          Rect.fromLTWH(
            dx + element.left,
            dy + element.top,
            element.width,
            element.height,
          ),
          barPaint,
        );
      } else if (element is BarcodeText) {
        final align = element.align == BarcodeTextAlign.left
            ? TextAlign.left
            : element.align == BarcodeTextAlign.right
                ? TextAlign.right
                : TextAlign.center;
        final builder = ui.ParagraphBuilder(
          ui.ParagraphStyle(textAlign: align, fontSize: element.height),
        )
          ..pushStyle(ui.TextStyle(color: Colors.black))
          ..addText(element.text);
        final paragraph = builder.build();
        paragraph.layout(ui.ParagraphConstraints(width: element.width));
        canvas.drawParagraph(
          paragraph,
          Offset(dx + element.left, dy + element.top),
        );
      }
    }

    final picture = recorder.endRecording();
    final image =
        await picture.toImage(imageWidth.toInt(), imageHeight.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  // ---------------------------------------------------------------------------
  // Generation run (progress + cancel)
  // ---------------------------------------------------------------------------

  Future<void> _generateAndShare() async {
    if (_validRows.isEmpty || _isProcessing) return;
    if (!_outputZip && !_outputLabelsPdf) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('choose_output'))),
      );
      return;
    }

    final rows = List<_BatchRow>.from(_validRows);
    final total = rows.length;
    setState(() {
      _isProcessing = true;
      _cancelRequested = false;
      _progress = 0;
      _processedCount = 0;
      _statusMessage = _t('generating', params: {'done': '0', 'total': '$total'});
      _lastOutputs = [];
    });

    final images = <({Uint8List pngBytes, String label, String fileName})>[];
    var cancelled = false;
    try {
      for (var i = 0; i < total; i++) {
        if (_cancelRequested) {
          cancelled = true;
          break;
        }
        final row = rows[i];
        final pngBytes = _selectedFormat == 'QR Code'
            ? await _generateQrImage(row.code)
            : await _generateBarcodeImage(
                row.code,
                _barcodeFor(_selectedFormat),
              );
        final safeName = ExportHelper.sanitizeFileName(row.name, maxLength: 40);
        images.add((
          pngBytes: pngBytes,
          label: row.name,
          fileName: '${(i + 1).toString().padLeft(3, '0')}_$safeName.png',
        ));

        if (mounted) {
          setState(() {
            _processedCount = i + 1;
            _progress = (i + 1) / total;
            _statusMessage = _t('generating', params: {
              'done': '${i + 1}',
              'total': '$total',
            });
          });
        }
        // Yield so progress paints and Cancel stays responsive.
        if (i % 4 == 3) {
          await Future<void>.delayed(Duration.zero);
        }
      }

      if (cancelled) {
        if (mounted) {
          setState(() {
            _isProcessing = false;
            _statusMessage =
                _t('cancelled_status', params: {'count': '$_processedCount'});
          });
        }
        return;
      }

      if (mounted) {
        setState(() => _statusMessage = _t('building_outputs'));
      }

      final stamp = ExportHelper.meaningfulName(
        prefix: 'scanview_batch',
        hint: _mode == _SourceMode.sku
            ? 'sku'
            : (_fileName?.replaceAll(RegExp(r'\.[^.]+$'), '') ?? 'codes'),
      );
      final outputs = <({Uint8List bytes, String fileName})>[];

      if (_outputZip) {
        final archive = Archive();
        for (final image in images) {
          archive.addFile(
            ArchiveFile(image.fileName, image.pngBytes.length, image.pngBytes),
          );
        }
        // Manifest so the ZIP is self-describing.
        final indexCsv = StringBuffer('file,name,code\r\n');
        for (var i = 0; i < rows.length; i++) {
          String csvCell(String value) =>
              '"${value.replaceAll('"', '""')}"';
          indexCsv.writeln(
            '${csvCell(images[i].fileName)},'
            '${csvCell(rows[i].name)},${csvCell(rows[i].code)}',
          );
        }
        final indexBytes = utf8.encode(indexCsv.toString());
        archive.addFile(ArchiveFile('index.csv', indexBytes.length, indexBytes));
        final zipBytes = ZipEncoder().encode(archive);
        if (zipBytes != null) {
          outputs.add((
            bytes: Uint8List.fromList(zipBytes),
            fileName: '$stamp.zip',
          ));
        }
      }

      if (_outputLabelsPdf) {
        final pdfBytes = await ExportHelper.buildLabelsPdf(
          items: [
            for (final image in images)
              (pngBytes: image.pngBytes, label: image.label),
          ],
          title:
              'ScanView Pro — ${_t('labels_title')} (${_selectedFormat})',
        );
        outputs.add((bytes: pdfBytes, fileName: '${stamp}_labels.pdf'));
      }

      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _lastOutputs = outputs;
        _statusMessage = _t('done_status', params: {
          'count': '$total',
          'skipped': '${_invalidRows.length}',
        });
      });

      // One share sheet with ZIP and/or PDF. The ads/review hook fires
      // inside shareFiles only when the share actually completes.
      await ExportHelper.shareFiles(
        context: context,
        files: outputs,
        shareText: 'ScanView Pro — $total ${_selectedFormat}',
      );
    } catch (e) {
      debugPrint('Batch generation failed: $e');
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusMessage = 'Error: $e';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    }
  }

  Future<void> _copyInvalidReport() async {
    final buffer = StringBuffer();
    for (final row in _invalidRows) {
      buffer.writeln(
        '${_t('row')} ${row.rowNumber}: ${row.value} '
        '(${_t(row.reasonKey)})',
      );
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_t('report_copied'))),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final loc = (String key) => AppLocalizations.of(context, key);
    final canGenerate = _validRows.isNotEmpty && !_isProcessing;

    return Scaffold(
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: _isProcessing
              ? OutlinedButton.icon(
                  onPressed: () =>
                      setState(() => _cancelRequested = true),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: Text(_t('cancel_generation')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 56),
                    foregroundColor: Colors.red,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                )
              : Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: canGenerate ? _generateAndShare : null,
                        icon: const Icon(Icons.auto_awesome, size: 22),
                        label: Text(
                          '${_t('generate_share')} (${_validRows.length})',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 56),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ),
                    if (_lastOutputs.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () => ExportHelper.shareFiles(
                          context: context,
                          files: _lastOutputs,
                        ),
                        icon: const Icon(Icons.ios_share, size: 20),
                        label: Text(_t('share_again')),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 56),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          SegmentedButton<_SourceMode>(
            segments: [
              ButtonSegment(
                value: _SourceMode.file,
                icon: const Icon(Icons.upload_file_outlined),
                label: Text(_t('source_file')),
              ),
              ButtonSegment(
                value: _SourceMode.sku,
                icon: const Icon(Icons.format_list_numbered),
                label: Text(_t('source_sku')),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: _isProcessing
                ? null
                : (selection) {
                    setState(() => _mode = selection.first);
                    _recompute();
                  },
          ),
          const SizedBox(height: 20),
          if (_mode == _SourceMode.file) ..._buildFileSection(loc),
          if (_mode == _SourceMode.sku) ..._buildSkuSection(),
          const SizedBox(height: 20),
          _buildFormatSection(loc),
          const SizedBox(height: 20),
          _buildSummarySection(loc),
          if (_invalidRows.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildInvalidReport(),
          ],
          const SizedBox(height: 20),
          _buildOutputsSection(),
          if (_isProcessing || _statusMessage.isNotEmpty) ...[
            const SizedBox(height: 20),
            _buildStatusSection(),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildFileSection(String Function(String) loc) {
    final columnCount = _columnCount;
    return [
      Row(
        children: [
          Expanded(
            flex: 3,
            child: OutlinedButton.icon(
              onPressed: _isProcessing ? null : _pickFile,
              icon: const Icon(Icons.upload_file, size: 22),
              label: Text(
                _fileName ?? loc('select_file'),
                overflow: TextOverflow.ellipsis,
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 54),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: OutlinedButton.icon(
            onPressed: _isProcessing
                ? null
                : () => ExportHelper.shareCsvTemplate(context: context),
            icon: const Icon(Icons.description_outlined, size: 20),
            label: Text(_t('get_template'), overflow: TextOverflow.ellipsis),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 54),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            ),
          ),
        ],
      ),
      if (_table.isEmpty) ...[
        const SizedBox(height: 16),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              children: [
                // Never an empty box until a file is loaded: each format
                // with its name in its place — a clean QR for QR Code,
                // and a real barcode of the selected format otherwise
                // (never a substitute QR). No logo, no app name.
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: _selectedFormat == 'QR Code'
                      ? Center(
                          child: DefaultCodePreview(
                            size: MediaQuery.of(context).size.width - 88,
                          ),
                        )
                      : DefaultBarcodePreview(
                          barcode: _barcodeFor(_selectedFormat),
                          example: _exampleFor(_selectedFormat),
                          width: double.infinity,
                          height: 150,
                        ),
                ),
                const SizedBox(height: 16),
                Text(
                  loc('batch_empty_title'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  _t('no_data_yet'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey.shade600),
                ),
              ],
            ),
          ),
        ),
      ] else ...[
        if (_sheetNames.length > 1) ...[
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            value: _selectedSheet,
            decoration: InputDecoration(
              labelText: _t('sheet'),
              prefixIcon: const Icon(Icons.table_chart_outlined),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            items: [
              for (final sheet in _sheetNames)
                DropdownMenuItem(value: sheet, child: Text(sheet)),
            ],
            onChanged: _isProcessing ? null : _onSheetChanged,
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                value: _codeColumn.clamp(0, columnCount - 1),
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _t('code_column'),
                  prefixIcon: const Icon(Icons.qr_code_2),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                items: [
                  for (var i = 0; i < columnCount; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        _columnLabel(i),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _isProcessing
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _codeColumn = value);
                          _recompute();
                        }
                      },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<int>(
                value: _nameColumn,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _t('name_column'),
                  prefixIcon: const Icon(Icons.label_outline),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: -1,
                    child: Text(
                      _t('no_name_column'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  for (var i = 0; i < columnCount; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        _columnLabel(i),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _isProcessing
                    ? null
                    : (value) {
                        if (value != null) {
                          setState(() => _nameColumn = value);
                          _recompute();
                        }
                      },
              ),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_t('skip_header')),
          value: _skipHeader,
          onChanged: _isProcessing
              ? null
              : (value) {
                  setState(() => _skipHeader = value);
                  _recompute();
                },
        ),
      ],
    ];
  }

  List<Widget> _buildSkuSection() {
    final skus = _skuValues();
    InputDecoration decoration(String label, IconData icon) {
      return InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      );
    }

    return [
      TextFormField(
        controller: _skuPrefixController,
        decoration: decoration(_t('sku_prefix'), Icons.text_fields),
      ),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: TextFormField(
              controller: _skuStartController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: decoration(_t('sku_start'), Icons.play_arrow),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: _skuCountController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: decoration(_t('sku_count'), Icons.numbers),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              controller: _skuDigitsController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: decoration(_t('sku_digits'), Icons.pin_outlined),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Icon(
            skus == null ? Icons.error_outline : Icons.check_circle_outline,
            size: 18,
            color: skus == null ? Colors.redAccent : Colors.green.shade700,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              skus == null
                  ? _t('sku_invalid')
                  : _t('sku_preview', params: {
                      'first': skus.first,
                      'last': skus.last,
                    }),
              style: TextStyle(
                color: skus == null ? Colors.redAccent : Colors.green.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _buildFormatSection(String Function(String) loc) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${loc('choose_format')}:',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedFormat,
                    items: _formats
                        .map(
                          (format) => DropdownMenuItem(
                            value: format,
                            child: Text(format),
                          ),
                        )
                        .toList(),
                    onChanged: _isProcessing
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _selectedFormat = value);
                              _recompute();
                            }
                          },
                  ),
                ),
              ],
            ),
            if (['EAN-13', 'EAN-8', 'UPC-A', 'UPC-E', 'ITF']
                .contains(_selectedFormat))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.orange,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${loc('numeric_warning')} $_selectedFormat.',
                        style: const TextStyle(
                          color: Colors.orange,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummarySection(String Function(String) loc) {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _validRows.isEmpty
                      ? Icons.info_outline
                      : Icons.check_circle,
                  color: _validRows.isEmpty
                      ? Colors.grey
                      : Colors.green.shade600,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _t('valid_rows', params: {'count': '${_validRows.length}'}),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: _validRows.isEmpty
                          ? null
                          : Colors.green.shade700,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
            if (_invalidRows.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.orange,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _t('invalid_rows', params: {
                        'count': '${_invalidRows.length}',
                      }),
                      style: const TextStyle(
                        color: Colors.orange,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_emptySkipped > 0) ...[
              const SizedBox(height: 6),
              Text(
                _t('empty_skipped', params: {'count': '$_emptySkipped'}),
                style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              ),
            ],
            if (_validRows.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Text(
                loc('preview'),
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              for (final row in _validRows.take(5))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        _selectedFormat == 'QR Code'
                            ? Icons.qr_code_2
                            : Icons.view_week,
                        size: 16,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          row.name == row.code
                              ? row.code
                              : '${row.name} — ${row.code}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_validRows.length > 5)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '... +${_validRows.length - 5} ${loc('more_items')}',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInvalidReport() {
    return Card(
      elevation: 1,
      color: Colors.orange.shade50,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ExpansionTile(
        leading: const Icon(
          Icons.report_problem_outlined,
          color: Colors.orange,
        ),
        title: Text(
          '${_t('invalid_report')} (${_invalidRows.length})',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        children: [
          for (final row in _invalidRows.take(50))
            ListTile(
              dense: true,
              title: Text(
                '${_t('row')} ${row.rowNumber}: '
                '${row.value.isEmpty ? '—' : row.value}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(_t(row.reasonKey)),
            ),
          if (_invalidRows.length > 50)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('... +${_invalidRows.length - 50}'),
            ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: _copyInvalidReport,
              icon: const Icon(Icons.copy, size: 18),
              label: Text(_t('copy_report')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutputsSection() {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _t('outputs'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_t('output_zip')),
              value: _outputZip,
              onChanged: _isProcessing
                  ? null
                  : (value) => setState(() => _outputZip = value ?? false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_t('output_pdf')),
              value: _outputLabelsPdf,
              onChanged: _isProcessing
                  ? null
                  : (value) =>
                      setState(() => _outputLabelsPdf = value ?? false),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusSection() {
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _statusMessage,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            if (_isProcessing) ...[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(
                  value: _progress,
                  minHeight: 10,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${(_progress * 100).toInt()}%',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
