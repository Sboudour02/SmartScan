import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/locale_provider.dart';
import '../utils/content_parser.dart';
import '../utils/history_manager.dart';
import '../utils/localization.dart';
import '../utils/security_helper.dart';
import '../widgets/custom_barcode_overlay.dart';

/// Scanner tab (ScanView Pro 1.3.0).
///
/// Camera lifecycle: the controller is created with `autoStart: false` and
/// is only started while ALL of these hold:
///  * this tab is the selected child of its [IndexedStack] (checked
///    directly on the render tree, re-checked every 400 ms and on every
///    [ScannerScreen.isActive] change — the screen is assumed to be the
///    first, visible tab at launch, so it starts on the first frame), and
///  * the app lifecycle is `resumed` ([WidgetsBindingObserver]), and
///  * no modal sheet / gallery picker is covering it.
/// Leaving the tab, backgrounding the app or opening the inventory list
/// stops the camera; coming back restarts it. A failed start (e.g. camera
/// permission denied) is never retried automatically in a loop — the error
/// screen offers an explicit retry plus gallery scanning, which works
/// without camera permission.
///
/// Modes: single scan (result card with per-type actions) and inventory
/// mode (continuous counting with optional duplicate rejection, a list,
/// and CSV export through the share sheet).
class ScannerScreen extends StatefulWidget {
  /// Test-only: injects a decoded scan through the real accept path
  /// (security check, result card, inventory) without a camera.
  @visibleForTesting
  static void Function(String value, String format)? debugInjectScan;

  /// Whether the host considers this tab active. Combined with the
  /// render-tree visibility check, so the camera also stops correctly if
  /// the host forgets to update this.
  final bool isActive;

  const ScannerScreen({super.key, this.isActive = true});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _InventoryItem {
  _InventoryItem({
    required this.value,
    required this.format,
    required this.type,
    required this.timestamp,
  });

  /// Sanitized payload as scanned. May contain a Wi-Fi password in memory;
  /// export/display always go through [ContentParser] redaction.
  final String value;
  final String format;
  final ScannedContentType type;
  final DateTime timestamp;
}

class _ScannerScreenState extends State<ScannerScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final MobileScannerController _controller = MobileScannerController(
    autoStart: false,
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );

  late final AnimationController _scanLineController;
  Timer? _visibilityTimer;

  // ── Camera desired-state inputs ──────────────────────────────────────────
  bool _tabPainted = true; // assumed first/visible tab at launch
  bool _appResumed = true;
  bool _sheetOpen = false;
  bool _pickingImage = false;
  bool _startAttempted = false;
  bool _syncing = false;
  bool _syncAgain = false;
  bool _forceAgain = false;

  bool get _cameraDesired =>
      widget.isActive && _tabPainted && _appResumed && !_sheetOpen && !_pickingImage;

  // ── Scan state ───────────────────────────────────────────────────────────
  ScannedContent? _result;
  String? _resultFormat;
  bool _showWifiPassword = false;
  bool _accepting = false;

  /// Confirmation counts: a code must be seen twice in quick succession
  /// before it is accepted, which rejects most misreads.
  final Map<String, int> _candidateCounts = {};
  final Map<String, DateTime> _candidateSeenAt = {};

  /// Values that must not be accepted again until the given time
  /// (just-closed result, blocked code, duplicate in inventory, ...).
  final Map<String, DateTime> _suppressUntil = {};

  // ── Inventory state ──────────────────────────────────────────────────────
  bool _inventoryMode = false;
  bool _rejectDuplicates = true;
  final List<_InventoryItem> _inventory = [];

  int get _uniqueInventoryCount => _inventory.map((e) => e.value).toSet().length;

  // ── Zoom ─────────────────────────────────────────────────────────────────
  double _zoom = 0; // normalized 0..1, as mobile_scanner expects
  double _zoomAtScaleStart = 0;

  /// Strings resolved during [build] (AppLocalizations listens to the
  /// locale provider, so it may only be read in build); callbacks and
  /// dialog/sheet builders read this snapshot instead.
  Map<String, String> _s = const {};

  String _str(String key, [Map<String, String> params = const {}]) {
    var value = _s[key] ?? _localStrings['en']?[key] ?? key;
    params.forEach((k, v) => value = value.replaceAll('{$k}', v));
    return value;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Lifecycle & camera synchronization
  // ─────────────────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _scanLineController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    WidgetsBinding.instance.addObserver(this);
    ScannerScreen.debugInjectScan = (value, format) {
      if (mounted) unawaited(_accept(value, format));
    };
    // First frame: the MobileScanner widget is attached by then, and the
    // render-tree check confirms whether this tab is really the visible
    // one before the camera is started.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshTabVisibility();
      unawaited(_syncCamera());
    });
    _visibilityTimer = Timer.periodic(
      const Duration(milliseconds: 400),
      (_) {
        if (_refreshTabVisibility()) unawaited(_syncCamera());
      },
    );
  }

  @override
  void didUpdateWidget(covariant ScannerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshTabVisibility();
        unawaited(_syncCamera());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed != _appResumed) {
      _appResumed = resumed;
      unawaited(_syncCamera());
    }
  }

  @override
  void dispose() {
    ScannerScreen.debugInjectScan = null;
    _visibilityTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _scanLineController.dispose();
    unawaited(_controller.dispose());
    super.dispose();
  }

  /// True when this screen is the painted child of every [IndexedStack]
  /// above it and is not under an [Offstage]. Returns whether the cached
  /// value changed.
  bool _refreshTabVisibility() {
    if (!mounted) return false;
    var painted = true;
    RenderObject? child = context.findRenderObject();
    if (child == null || !child.attached) {
      painted = false;
    } else {
      RenderObject? parent = child.parent;
      while (parent != null && painted) {
        if (parent is RenderOffstage && parent.offstage) {
          painted = false;
        } else if (parent is RenderIndexedStack) {
          final index = parent.index;
          RenderObject? selected;
          if (index != null) {
            var i = 0;
            RenderObject? node = parent.firstChild;
            while (node != null) {
              if (i == index) {
                selected = node;
                break;
              }
              i++;
              node = (node.parentData as StackParentData?)?.nextSibling;
            }
          }
          if (!identical(selected, child)) painted = false;
        }
        child = parent;
        parent = parent.parent;
      }
    }
    final changed = painted != _tabPainted;
    _tabPainted = painted;
    return changed;
  }

  /// Reconciles the camera with [_cameraDesired]. Safe to call often and
  /// concurrently; calls are coalesced. A failed start is only retried on
  /// [forceStart] (retry button) or after the tab was hidden and shown
  /// again — never in a permission-dialog loop.
  Future<void> _syncCamera({bool forceStart = false}) async {
    if (_syncing) {
      _syncAgain = true;
      _forceAgain = _forceAgain || forceStart;
      return;
    }
    _syncing = true;
    try {
      var force = forceStart;
      do {
        _syncAgain = false;
        force = force || _forceAgain;
        _forceAgain = false;
        if (!mounted) break;

        final desired = _cameraDesired;
        if (desired) {
          if (!_scanLineController.isAnimating) {
            _scanLineController.repeat(reverse: true);
          }
        } else if (_scanLineController.isAnimating) {
          _scanLineController.stop();
        }

        final state = _controller.value;
        if (desired && !state.isRunning && !state.isStarting) {
          if (state.error == null || force || !_startAttempted) {
            _startAttempted = true;
            try {
              await _controller.start();
              if (mounted && _controller.value.isRunning) {
                setState(() => _zoom = 0);
              }
            } on MobileScannerException catch (e) {
              // controllerInitializing: a start is already in flight; the
              // loop below re-evaluates once it settles. Other codes are
              // surfaced through the controller state / errorBuilder.
              debugPrint('Scanner start: ${e.errorCode}');
            } catch (e) {
              debugPrint('Scanner start failed: $e');
            }
            // Desired state may have flipped while starting (tab switch,
            // backgrounding, permission dialog): reconcile once more,
            // unless the start failed — then wait for an explicit retry.
            if (_controller.value.error == null &&
                _cameraDesired != _controller.value.isRunning) {
              _syncAgain = true;
            }
          }
        } else if (!desired && state.isRunning) {
          try {
            await _controller.stop();
          } catch (e) {
            debugPrint('Scanner stop failed: $e');
          }
          _candidateCounts.clear();
          _candidateSeenAt.clear();
        }

        // Leaving the tab re-arms one automatic start attempt for the
        // next visit (permission may have been granted meanwhile).
        // Lifecycle/sheet pauses deliberately do not, so returning from
        // the permission dialog cannot immediately re-trigger it.
        if (!widget.isActive || !_tabPainted) _startAttempted = false;
        force = false;
      } while (_syncAgain && mounted);
    } finally {
      _syncing = false;
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Detection & acceptance
  // ─────────────────────────────────────────────────────────────────────────

  bool _isValidBarcodeFormat(Barcode barcode) {
    final value = barcode.rawValue;
    if (value == null || value.isEmpty) return false;
    switch (barcode.format) {
      case BarcodeFormat.ean13:
        return RegExp(r'^\d{13}$').hasMatch(value);
      case BarcodeFormat.ean8:
        return RegExp(r'^\d{8}$').hasMatch(value);
      case BarcodeFormat.upcA:
        return RegExp(r'^\d{12}$').hasMatch(value);
      case BarcodeFormat.upcE:
        return RegExp(r'^\d{6}$').hasMatch(value);
      case BarcodeFormat.code39:
      case BarcodeFormat.code93:
      case BarcodeFormat.code128:
      case BarcodeFormat.itf14:
        return value.length >= 3;
      default:
        return true;
    }
  }

  String _formatLabel(BarcodeFormat format) {
    switch (format) {
      case BarcodeFormat.qrCode:
        return 'QR';
      case BarcodeFormat.ean13:
        return 'EAN-13';
      case BarcodeFormat.ean8:
        return 'EAN-8';
      case BarcodeFormat.upcA:
        return 'UPC-A';
      case BarcodeFormat.upcE:
        return 'UPC-E';
      case BarcodeFormat.code128:
        return 'Code 128';
      case BarcodeFormat.code39:
        return 'Code 39';
      case BarcodeFormat.code93:
        return 'Code 93';
      case BarcodeFormat.itf14:
        return 'ITF-14';
      case BarcodeFormat.dataMatrix:
        return 'Data Matrix';
      case BarcodeFormat.pdf417:
        return 'PDF417';
      case BarcodeFormat.aztec:
        return 'Aztec';
      case BarcodeFormat.codabar:
        return 'Codabar';
      default:
        return format.name;
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (!_cameraDesired || _accepting) return;
    if (!_inventoryMode && _result != null) return;
    for (final barcode in capture.barcodes) {
      _considerBarcode(barcode);
    }
  }

  void _considerBarcode(Barcode barcode) {
    if (!_isValidBarcodeFormat(barcode)) return;
    final value = barcode.rawValue!;
    final now = DateTime.now();

    final suppressedUntil = _suppressUntil[value];
    if (suppressedUntil != null && now.isBefore(suppressedUntil)) return;

    // Prune stale candidates, then require two sightings within ~1.2 s.
    _candidateSeenAt.removeWhere(
      (_, seenAt) => now.difference(seenAt).inMilliseconds > 1200,
    );
    _candidateCounts.removeWhere((key, _) => !_candidateSeenAt.containsKey(key));
    _candidateSeenAt[value] = now;
    final count = (_candidateCounts[value] ?? 0) + 1;
    _candidateCounts[value] = count;
    if (count < 2) return;
    _candidateCounts.remove(value);
    _candidateSeenAt.remove(value);

    unawaited(_accept(value, _formatLabel(barcode.format)));
  }

  void _suppress(String value, Duration duration) {
    _suppressUntil[value] = DateTime.now().add(duration);
  }

  Future<void> _accept(String rawValue, String format) async {
    if (_accepting || !mounted) return;
    _accepting = true;
    try {
      final security = SecurityHelper.analyzeContent(rawValue);
      final langCode =
          Provider.of<LocaleProvider>(context, listen: false)
              .locale
              .languageCode;

      if (security.level == SecurityLevel.blocked) {
        _suppress(rawValue, const Duration(seconds: 5));
        if (!mounted) return;
        if (_inventoryMode) {
          _snack(security.getMessage(langCode), isError: true);
        } else {
          await SecurityHelper.handleSecurityResult(
            context,
            security,
            langCode: langCode,
          );
        }
        return;
      }

      if (security.level == SecurityLevel.warning && !_inventoryMode) {
        // In inventory mode nothing is opened, so a warning does not
        // interrupt counting; the single-scan result still asks first.
        if (!mounted) return;
        final proceed = await SecurityHelper.handleSecurityResult(
          context,
          security,
          langCode: langCode,
        );
        if (!proceed) {
          _suppress(rawValue, const Duration(seconds: 5));
          return;
        }
      }

      if (security.level == SecurityLevel.sanitized &&
          !_inventoryMode &&
          mounted) {
        await SecurityHelper.handleSecurityResult(
          context,
          security,
          langCode: langCode,
        );
      }

      final safeValue = security.sanitizedContent ?? rawValue;
      if (!mounted) return;

      if (_inventoryMode) {
        _acceptInventory(safeValue, format);
      } else {
        await _acceptSingle(safeValue, format);
      }
    } finally {
      _accepting = false;
    }
  }

  Future<void> _acceptSingle(String value, String format) async {
    final parsed = ContentParser.parse(value);
    setState(() {
      _result = parsed;
      _resultFormat = format;
      _showWifiPassword = false;
    });
    HapticFeedback.vibrate();
    SystemSound.play(SystemSoundType.click);
    // historyContent never contains a Wi-Fi password.
    await HistoryManager.addHistory(
      HistoryItem(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        type: 'Scan',
        content: parsed.historyContent,
        format: format,
        timestamp: DateTime.now(),
      ),
    );
  }

  void _acceptInventory(String value, String format) {
    if (_rejectDuplicates && _inventory.any((e) => e.value == value)) {
      _suppress(value, const Duration(seconds: 3));
      HapticFeedback.heavyImpact();
      _snack(_str('already_counted'), isError: true);
      return;
    }
    setState(() {
      _inventory.add(
        _InventoryItem(
          value: value,
          format: format,
          type: ContentParser.parse(value).type,
          timestamp: DateTime.now(),
        ),
      );
    });
    // Same code still in frame must not be counted again immediately,
    // even when duplicates are allowed.
    _suppress(value, const Duration(seconds: 2));
    HapticFeedback.mediumImpact();
    SystemSound.play(SystemSoundType.click);
    _snack(
      _str('added_item', {'n': '${_inventory.length}'}),
      duration: const Duration(milliseconds: 900),
    );
  }

  void _closeResult() {
    final value = _result?.raw;
    setState(() {
      _result = null;
      _resultFormat = null;
      _showWifiPassword = false;
    });
    // The code is usually still in front of the camera; give the user a
    // moment to move away before it can be accepted again.
    if (value != null) _suppress(value, const Duration(milliseconds: 2500));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Gallery
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _pickFromGallery() async {
    if (_pickingImage) return;
    _pickingImage = true;
    unawaited(_syncCamera());
    try {
      final xFile = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (xFile == null || !mounted) return;
      final capture = await _controller.analyzeImage(xFile.path);
      final valid = (capture?.barcodes ?? const <Barcode>[])
          .where(_isValidBarcodeFormat)
          .toList();
      if (valid.isEmpty) {
        if (mounted) _snack(_str('no_qr_found'));
        return;
      }
      // A deliberately picked image needs no two-sighting confirmation.
      // Single mode takes the first code; inventory takes them all.
      final toAccept = _inventoryMode ? valid : valid.take(1);
      for (final barcode in toAccept) {
        _suppressUntil.remove(barcode.rawValue);
        await _accept(barcode.rawValue!, _formatLabel(barcode.format));
        if (!mounted) return;
      }
    } catch (e) {
      debugPrint('Gallery scan failed: $e');
      if (mounted) _snack(_str('no_qr_found'), isError: true);
    } finally {
      _pickingImage = false;
      if (mounted) unawaited(_syncCamera());
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Result actions
  // ─────────────────────────────────────────────────────────────────────────

  void _snack(
    String message, {
    bool isError = false,
    Duration duration = const Duration(seconds: 2),
  }) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.redAccent : null,
        behavior: SnackBarBehavior.floating,
        duration: duration,
      ),
    );
  }

  Future<void> _copyText(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack(message);
  }

  /// Opens [uri] after re-checking the scheme allowlist. Web/maps links
  /// ask for confirmation with the full destination first; tel/mailto/sms
  /// open their app's compose/dial screen, which is its own confirmation.
  Future<void> _launch(ScannedContent content) async {
    final uri = content.uri;
    if (uri == null ||
        !ContentParser.allowedSchemes.contains(uri.scheme.toLowerCase())) {
      _snack(_str('link_blocked'), isError: true);
      return;
    }
    if (content.type == ScannedContentType.url ||
        content.type == ScannedContentType.geo) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            _str(
              content.type == ScannedContentType.geo
                  ? 'open_map'
                  : 'open_link_title',
            ),
          ),
          content: SelectableText(uri.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_str('cancel')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_str('open')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      final launched =
          await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched) _snack(_str('cannot_open_link'), isError: true);
    } catch (e) {
      debugPrint('Launch failed: $e');
      _snack(_str('cannot_open_link'), isError: true);
    }
  }

  Future<void> _shareContact(ScannedContent content) async {
    final vcard = ContentParser.toVCard(content.raw);
    if (vcard == null) {
      await _shareText(content.shareText);
      return;
    }
    try {
      final tempDir = await getTemporaryDirectory();
      final safeName = (content.contactName ?? 'contact')
          .replaceAll(RegExp(r'[^\w\- ]'), '')
          .trim()
          .replaceAll(' ', '_');
      final file = File(
        '${tempDir.path}/${safeName.isEmpty ? 'contact' : safeName}.vcf',
      );
      await file.writeAsString(vcard);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/vcard')],
          subject: content.contactName,
        ),
      );
    } catch (e) {
      debugPrint('Contact share failed: $e');
      await _shareText(content.shareText);
    }
  }

  Future<void> _shareText(String text) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text));
    } catch (e) {
      debugPrint('Share failed: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Inventory list & CSV export
  // ─────────────────────────────────────────────────────────────────────────

  String _csvEscape(String value) => '"${value.replaceAll('"', '""')}"';

  Future<void> _exportInventoryCsv() async {
    if (_inventory.isEmpty) {
      _snack(_str('list_empty'));
      return;
    }
    final buffer = StringBuffer('\uFEFFindex,value,format,type,timestamp\n');
    for (var i = 0; i < _inventory.length; i++) {
      final item = _inventory[i];
      // Wi-Fi passwords are redacted from exports as well as history.
      final value = ContentParser.parse(item.value).redactedRaw;
      buffer.writeln(
        [
          '${i + 1}',
          _csvEscape(value),
          _csvEscape(item.format),
          item.type.name,
          item.timestamp.toIso8601String(),
        ].join(','),
      );
    }
    try {
      final tempDir = await getTemporaryDirectory();
      final now = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp =
          '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}${two(now.second)}';
      final file = File('${tempDir.path}/scanview_inventory_$stamp.csv');
      await file.writeAsString(buffer.toString());
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/csv')],
          subject: _str('inventory'),
          title: _str('export_csv'),
        ),
      );
    } catch (e) {
      debugPrint('CSV export failed: $e');
      _snack(_str('cannot_open_link'), isError: true);
    }
  }

  Future<void> _showInventorySheet() async {
    _sheetOpen = true;
    unawaited(_syncCamera());
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) {
          return StatefulBuilder(
            builder: (context, setSheetState) {
              void refresh(VoidCallback fn) {
                setState(fn);
                setSheetState(() {});
              }

              final items = _inventory.reversed.toList();
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            _str('inventory'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Chip(
                            label: Text(
                              _str('items', {'n': '${_inventory.length}'}),
                            ),
                          ),
                          Chip(
                            label: Text(
                              _str('unique_items', {
                                'n': '$_uniqueInventoryCount',
                              }),
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_str('no_duplicates')),
                        value: _rejectDuplicates,
                        onChanged: (value) =>
                            refresh(() => _rejectDuplicates = value),
                      ),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 32),
                          child: Text(
                            _str('list_empty'),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight:
                                MediaQuery.sizeOf(context).height * 0.45,
                          ),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: items.length,
                            separatorBuilder: (_, __) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final item = items[index];
                              final parsed = ContentParser.parse(item.value);
                              final time =
                                  '${item.timestamp.hour.toString().padLeft(2, '0')}:'
                                  '${item.timestamp.minute.toString().padLeft(2, '0')}:'
                                  '${item.timestamp.second.toString().padLeft(2, '0')}';
                              return ListTile(
                                dense: true,
                                leading: CircleAvatar(
                                  radius: 16,
                                  child: Text(
                                    '${_inventory.length - index}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                title: Text(
                                  parsed.displayText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${parsed.redactedRaw} · ${item.format} · $time',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  tooltip: _str('remove_item'),
                                  onPressed: () => refresh(
                                    () => _inventory.remove(item),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _inventory.isEmpty
                                  ? null
                                  : () async {
                                      final confirmed =
                                          await showDialog<bool>(
                                        context: context,
                                        builder: (dialogContext) =>
                                            AlertDialog(
                                          title: Text(_str('clear_list')),
                                          content: Text(
                                            _str('items', {
                                              'n': '${_inventory.length}',
                                            }),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(
                                                dialogContext,
                                                false,
                                              ),
                                              child: Text(_str('cancel')),
                                            ),
                                            ElevatedButton(
                                              onPressed: () => Navigator.pop(
                                                dialogContext,
                                                true,
                                              ),
                                              child: Text(_str('clear')),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirmed == true) {
                                        refresh(() => _inventory.clear());
                                      }
                                    },
                              icon: const Icon(Icons.delete_sweep_outlined),
                              label: Text(_str('clear_list')),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: _inventory.isEmpty
                                  ? null
                                  : _exportInventoryCsv,
                              icon: const Icon(Icons.share),
                              label: Text(_str('export_csv')),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      _sheetOpen = false;
      if (mounted) unawaited(_syncCamera());
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Camera controls
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _toggleTorch() async {
    final state = _controller.value;
    if (!state.isRunning || state.torchState == TorchState.unavailable) {
      return;
    }
    try {
      await _controller.toggleTorch();
    } catch (e) {
      debugPrint('Torch toggle failed: $e');
    }
  }

  Future<void> _switchCamera() async {
    if (!_controller.value.isRunning) return;
    try {
      await _controller.switchCamera();
      if (mounted) setState(() => _zoom = 0);
    } catch (e) {
      debugPrint('Camera switch failed: $e');
    }
  }

  void _setZoom(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if ((clamped - _zoom).abs() < 0.005) return;
    setState(() => _zoom = clamped);
    if (_controller.value.isRunning) {
      unawaited(_applyZoom(clamped));
    }
  }

  Future<void> _applyZoom(double value) async {
    try {
      await _controller.setZoomScale(value);
    } catch (e) {
      debugPrint('Zoom failed: $e');
    }
  }

  void _toggleInventoryMode() {
    setState(() {
      _inventoryMode = !_inventoryMode;
      if (_inventoryMode) {
        _result = null;
        _resultFormat = null;
      }
    });
    _candidateCounts.clear();
    _candidateSeenAt.clear();
    if (_inventoryMode) _snack(_str('inventory_hint'));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // UI
  // ─────────────────────────────────────────────────────────────────────────

  Map<String, String> _resolveStrings(BuildContext context) {
    final lang =
        Provider.of<LocaleProvider>(context).locale.languageCode;
    final resolved = <String, String>{};
    for (final key in _allStringKeys) {
      final fromApp = AppLocalizations.of(context, key);
      resolved[key] = fromApp != key
          ? fromApp
          : (_localStrings[lang]?[key] ?? _localStrings['en']?[key] ?? key);
    }
    return resolved;
  }

  @override
  Widget build(BuildContext context) {
    _s = _resolveStrings(context);
    final theme = Theme.of(context);

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            onDetectError: (error, _) =>
                debugPrint('Scanner detect error: $error'),
            placeholderBuilder: (_) => _buildPlaceholder(theme),
            errorBuilder: (_, error) => _buildError(theme, error),
          ),

          // Pinch-to-zoom over the preview (below all controls).
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onScaleStart: (_) => _zoomAtScaleStart = _zoom,
              onScaleUpdate: (details) {
                if (details.pointerCount >= 2) {
                  _setZoom(_zoomAtScaleStart + (details.scale - 1) * 0.6);
                }
              },
            ),
          ),

          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _controller,
            builder: (context, state, _) {
              if (!state.isRunning || state.error != null) {
                return const SizedBox.shrink();
              }
              return IgnorePointer(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_result != null)
                      RepaintBoundary(
                        child: CustomBarcodeOverlay(controller: _controller),
                      )
                    else
                      _buildScanFrame(theme),
                  ],
                ),
              );
            },
          ),

          Positioned(top: 0, left: 0, right: 0, child: _buildTopBar(theme)),

          if (_inventoryMode && _result == null) _buildInventoryBar(theme),

          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _controller,
            builder: (context, state, _) {
              if (!state.isRunning || _result != null) {
                return const SizedBox.shrink();
              }
              return Positioned(
                left: 16,
                right: 16,
                bottom: _inventoryMode ? 132 : 24,
                child: _buildZoomControl(theme),
              );
            },
          ),

          if (_result != null) _buildResultCard(theme, _result!),
        ],
      ),
    );
  }

  Widget _buildPlaceholder(ThemeData theme) {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.white),
            const SizedBox(height: 16),
            Text(
              _str('starting_camera'),
              style: const TextStyle(color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(ThemeData theme, MobileScannerException error) {
    final isPermission =
        error.errorCode == MobileScannerErrorCode.permissionDenied;
    final isUnsupported =
        error.errorCode == MobileScannerErrorCode.unsupported;
    final title = isPermission
        ? _str('camera_permission_title')
        : isUnsupported
            ? _str('camera_unsupported_title')
            : _str('camera_error_title');
    final body = isPermission
        ? _str('camera_permission_body')
        : isUnsupported
            ? _str('camera_unsupported_body')
            : _str('camera_error_body');
    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 96, 32, 32),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isPermission
                      ? Icons.no_photography_outlined
                      : Icons.videocam_off_outlined,
                  color: Colors.white,
                  size: 64,
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white70,
                  ),
                ),
                const SizedBox(height: 28),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    if (!isUnsupported)
                      ElevatedButton.icon(
                        onPressed: () =>
                            unawaited(_syncCamera(forceStart: true)),
                        icon: const Icon(Icons.refresh),
                        label: Text(_str('retry')),
                      ),
                    OutlinedButton.icon(
                      onPressed: _pickFromGallery,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white54),
                      ),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: Text(_str('scan_from_gallery')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScanFrame(ThemeData theme) {
    const size = 260.0;
    final color = _inventoryMode
        ? theme.colorScheme.secondary
        : theme.colorScheme.primary;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColorFiltered(
          colorFilter: ColorFilter.mode(
            Colors.black.withValues(alpha: 0.55),
            BlendMode.srcOut,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                decoration: const BoxDecoration(
                  color: Colors.black,
                  backgroundBlendMode: BlendMode.dstOut,
                ),
              ),
              Center(
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
              ),
            ],
          ),
        ),
        Center(
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              children: [
                for (final alignment in const [
                  Alignment.topLeft,
                  Alignment.topRight,
                  Alignment.bottomLeft,
                  Alignment.bottomRight,
                ])
                  Align(
                    alignment: alignment,
                    child: _corner(alignment, color),
                  ),
                AnimatedBuilder(
                  animation: _scanLineController,
                  builder: (context, _) => Positioned(
                    top: 12 + _scanLineController.value * (size - 27),
                    left: 14,
                    right: 14,
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(2),
                        boxShadow: [
                          BoxShadow(
                            color: color.withValues(alpha: 0.7),
                            blurRadius: 10,
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          top: MediaQuery.sizeOf(context).height * 0.5 + size / 2 + 20,
          child: Text(
            _inventoryMode ? _str('inventory_hint') : _str('scan_hint'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              shadows: [Shadow(color: Colors.black, blurRadius: 8)],
            ),
          ),
        ),
      ],
    );
  }

  Widget _corner(Alignment alignment, Color color) {
    const length = 34.0;
    const thickness = 5.0;
    final isTop = alignment.y < 0;
    final isLeft = alignment.x < 0;
    final side = BorderSide(color: color, width: thickness);
    return Container(
      width: length,
      height: length,
      decoration: BoxDecoration(
        border: Border(
          top: isTop ? side : BorderSide.none,
          bottom: isTop ? BorderSide.none : side,
          left: isLeft ? side : BorderSide.none,
          right: isLeft ? BorderSide.none : side,
        ),
        borderRadius: BorderRadius.only(
          topLeft: isTop && isLeft ? const Radius.circular(20) : Radius.zero,
          topRight: isTop && !isLeft ? const Radius.circular(20) : Radius.zero,
          bottomLeft:
              !isTop && isLeft ? const Radius.circular(20) : Radius.zero,
          bottomRight:
              !isTop && !isLeft ? const Radius.circular(20) : Radius.zero,
        ),
      ),
    );
  }

  Widget _buildTopBar(ThemeData theme) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            ValueListenableBuilder<MobileScannerState>(
              valueListenable: _controller,
              builder: (context, state, _) {
                final torch = state.torchState;
                final unavailable = torch == TorchState.unavailable;
                final on = torch == TorchState.on || torch == TorchState.auto;
                return _topButton(
                  icon: unavailable
                      ? Icons.flash_off_outlined
                      : on
                          ? Icons.flash_on
                          : Icons.flash_off,
                  label: unavailable
                      ? _str('flash_unavailable')
                      : on
                          ? _str('flash_on')
                          : _str('flash_off'),
                  active: on && !unavailable,
                  enabled: state.isRunning && !unavailable,
                  onPressed: _toggleTorch,
                );
              },
            ),
            const Spacer(),
            _topButton(
              icon: Icons.photo_library_outlined,
              label: _str('gallery'),
              showLabel: false,
              onPressed: _pickFromGallery,
            ),
            const SizedBox(width: 8),
            _topButton(
              icon: Icons.cameraswitch_rounded,
              label: _str('switch_camera'),
              showLabel: false,
              onPressed: _switchCamera,
            ),
            const SizedBox(width: 8),
            _topButton(
              icon: _inventoryMode
                  ? Icons.qr_code_scanner
                  : Icons.inventory_2_outlined,
              label: _inventoryMode
                  ? _str('single_mode')
                  : _str('inventory_mode'),
              showLabel: MediaQuery.sizeOf(context).width >= 380,
              active: _inventoryMode,
              badge: _inventoryMode && _inventory.isNotEmpty
                  ? '${_inventory.length}'
                  : null,
              onPressed: _toggleInventoryMode,
            ),
          ],
        ),
      ),
    );
  }

  Widget _topButton({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool active = false,
    bool enabled = true,
    bool showLabel = true,
    String? badge,
  }) {
    final foreground = !enabled
        ? Colors.white38
        : active
            ? Colors.amber
            : Colors.white;
    return Tooltip(
      message: label,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: enabled ? onPressed : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(icon, color: foreground, size: 24),
                    if (badge != null)
                      Positioned(
                        top: -6,
                        right: -10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.redAccent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            badge,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (showLabel) ...[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildZoomControl(ThemeData theme) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.zoom_out, color: Colors.white),
              tooltip: _str('zoom'),
              onPressed: () => _setZoom(_zoom - 0.1),
            ),
            Expanded(
              child: Slider(
                value: _zoom,
                onChanged: _setZoom,
                activeColor: Colors.white,
                inactiveColor: Colors.white38,
              ),
            ),
            SizedBox(
              width: 44,
              child: Text(
                '${(_zoom * 100).round()}%',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.zoom_in, color: Colors.white),
              tooltip: _str('zoom'),
              onPressed: () => _setZoom(_zoom + 0.1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInventoryBar(ThemeData theme) {
    return Positioned(
      left: 16,
      right: 16,
      bottom: 24,
      child: Material(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        elevation: 8,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_inventory.length}',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    _str('unique_items', {'n': '$_uniqueInventoryCount'}),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.list_alt),
                tooltip: _str('view_list'),
                onPressed: _showInventorySheet,
              ),
              IconButton(
                icon: const Icon(Icons.share),
                tooltip: _str('export_csv'),
                onPressed: _inventory.isEmpty ? null : _exportInventoryCsv,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Result card ──────────────────────────────────────────────────────────

  IconData _typeIcon(ScannedContentType type) {
    switch (type) {
      case ScannedContentType.url:
        return Icons.language;
      case ScannedContentType.phone:
        return Icons.phone;
      case ScannedContentType.email:
        return Icons.email_outlined;
      case ScannedContentType.sms:
        return Icons.sms_outlined;
      case ScannedContentType.wifi:
        return Icons.wifi;
      case ScannedContentType.contact:
        return Icons.contact_page_outlined;
      case ScannedContentType.geo:
        return Icons.place_outlined;
      case ScannedContentType.text:
        return Icons.qr_code_scanner;
    }
  }

  String _typeLabel(ScannedContentType type) =>
      _str('type_${type.name}');

  Widget _buildResultCard(ThemeData theme, ScannedContent content) {
    final primary = theme.colorScheme.primary;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [
            BoxShadow(color: Colors.black45, blurRadius: 24, spreadRadius: 4),
          ],
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(_typeIcon(content.type), color: primary),
                const SizedBox(width: 8),
                Chip(
                  label: Text(_typeLabel(content.type)),
                  visualDensity: VisualDensity.compact,
                ),
                if (_resultFormat != null) ...[
                  const SizedBox(width: 8),
                  Chip(
                    label: Text(_resultFormat!),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: _str('close'),
                  onPressed: _closeResult,
                ),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 150),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(
                      content.displayText,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    ..._resultDetails(theme, content),
                  ],
                ),
              ),
            ),
            if (content.blockedScheme != null) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.shield_outlined,
                    color: Colors.redAccent,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _str('link_blocked'),
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: _resultActions(theme, content),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _resultDetails(ThemeData theme, ScannedContent content) {
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget line(String text) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: SelectableText(text, textAlign: TextAlign.center, style: small),
        );

    switch (content.type) {
      case ScannedContentType.url:
        return [if (content.raw != content.displayText) line(content.raw)];
      case ScannedContentType.email:
        return [
          if (content.emailSubject != null &&
              content.emailSubject!.isNotEmpty)
            line(content.emailSubject!),
          if (content.emailBody != null && content.emailBody!.isNotEmpty)
            line(content.emailBody!),
        ];
      case ScannedContentType.sms:
        return [
          if (content.smsBody != null && content.smsBody!.isNotEmpty)
            line(content.smsBody!),
        ];
      case ScannedContentType.wifi:
        return [
          if (content.wifiSecurity != null &&
              content.wifiSecurity!.isNotEmpty)
            line(
              '${_str('wifi_security')}: ${content.wifiSecurity}'
              '${content.wifiHidden ? ' · ${_str('wifi_hidden')}' : ''}',
            ),
          if (content.wifiPassword != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: SelectableText(
                      _showWifiPassword
                          ? content.wifiPassword!
                          : '••••••••',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      _showWifiPassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 20,
                    ),
                    tooltip: _showWifiPassword
                        ? _str('hide_password')
                        : _str('show_password'),
                    onPressed: () => setState(
                      () => _showWifiPassword = !_showWifiPassword,
                    ),
                  ),
                ],
              ),
            ),
        ];
      case ScannedContentType.contact:
        return [line(content.raw)];
      case ScannedContentType.text:
        return [
          if (content.raw != content.displayText) line(content.raw),
        ];
      case ScannedContentType.phone:
      case ScannedContentType.geo:
        return const [];
    }
  }

  List<Widget> _resultActions(ThemeData theme, ScannedContent content) {
    final primaryStyle = ElevatedButton.styleFrom(
      backgroundColor: theme.colorScheme.primary,
      foregroundColor: theme.colorScheme.onPrimary,
    );
    final actions = <Widget>[];

    // Primary, type-specific action.
    switch (content.type) {
      case ScannedContentType.url:
        if (content.uri != null) {
          actions.add(
            ElevatedButton.icon(
              style: primaryStyle,
              onPressed: () => _launch(content),
              icon: const Icon(Icons.open_in_browser),
              label: Text(_str('open')),
            ),
          );
        }
        break;
      case ScannedContentType.geo:
        if (content.uri != null) {
          actions.add(
            ElevatedButton.icon(
              style: primaryStyle,
              onPressed: () => _launch(content),
              icon: const Icon(Icons.map_outlined),
              label: Text(_str('open_map')),
            ),
          );
        }
        break;
      case ScannedContentType.phone:
        if (content.uri != null) {
          actions.add(
            ElevatedButton.icon(
              style: primaryStyle,
              onPressed: () => _launch(content),
              icon: const Icon(Icons.call),
              label: Text(_str('call')),
            ),
          );
        }
        break;
      case ScannedContentType.email:
        if (content.uri != null) {
          actions.add(
            ElevatedButton.icon(
              style: primaryStyle,
              onPressed: () => _launch(content),
              icon: const Icon(Icons.email_outlined),
              label: Text(_str('send_email')),
            ),
          );
        }
        break;
      case ScannedContentType.sms:
        if (content.uri != null) {
          actions.add(
            ElevatedButton.icon(
              style: primaryStyle,
              onPressed: () => _launch(content),
              icon: const Icon(Icons.sms_outlined),
              label: Text(_str('send_sms')),
            ),
          );
        }
        break;
      case ScannedContentType.wifi:
        if (content.wifiPassword != null) {
          actions.add(
            ElevatedButton.icon(
              style: primaryStyle,
              onPressed: () => _copyText(
                content.wifiPassword!,
                _str('copied'),
              ),
              icon: const Icon(Icons.key_outlined),
              label: Text(_str('copy_password')),
            ),
          );
        }
        break;
      case ScannedContentType.contact:
        actions.add(
          ElevatedButton.icon(
            style: primaryStyle,
            onPressed: () => _shareContact(content),
            icon: const Icon(Icons.person_add_alt),
            label: Text(_str('add_contact')),
          ),
        );
        break;
      case ScannedContentType.text:
        break;
    }

    // Copy / share are always available and never leak a Wi-Fi password
    // (shareText is redacted for Wi-Fi).
    actions.add(
      ElevatedButton.icon(
        onPressed: () => _copyText(
          content.isWifi
              ? (content.wifiSsid ?? content.shareText)
              : content.shareText,
          _str('copied'),
        ),
        icon: const Icon(Icons.copy),
        label: Text(_str(content.isWifi ? 'copy_ssid' : 'copy')),
      ),
    );
    actions.add(
      ElevatedButton.icon(
        onPressed: () => content.isContact
            ? _shareContact(content)
            : _shareText(content.shareText),
        icon: const Icon(Icons.share),
        label: Text(_str('share')),
      ),
    );
    return actions;
  }
}

// ───────────────────────────────────────────────────────────────────────────
// Strings: existing AppLocalizations keys are used whenever they exist;
// the keys below are defined locally (en/ar/fr) so this file does not
// depend on localization.dart being updated first. If a key is later added
// there, the AppLocalizations value wins automatically.
// ───────────────────────────────────────────────────────────────────────────

const List<String> _allStringKeys = [
  // Existing AppLocalizations keys.
  'open',
  'cancel',
  'close',
  'clear',
  'copy',
  'share',
  'copied',
  'no_qr_found',
  'switch_camera',
  'copy_password',
  'add_contact',
  'send_email',
  'send_sms',
  'open_map',
  'open_link_title',
  'link_blocked',
  'cannot_open_link',
  // Local keys.
  'call',
  'gallery',
  'scan_from_gallery',
  'flash_on',
  'flash_off',
  'flash_unavailable',
  'zoom',
  'scan_hint',
  'starting_camera',
  'camera_permission_title',
  'camera_permission_body',
  'camera_error_title',
  'camera_error_body',
  'camera_unsupported_title',
  'camera_unsupported_body',
  'retry',
  'inventory_mode',
  'single_mode',
  'inventory',
  'inventory_hint',
  'items',
  'unique_items',
  'no_duplicates',
  'export_csv',
  'clear_list',
  'list_empty',
  'added_item',
  'already_counted',
  'view_list',
  'remove_item',
  'type_url',
  'type_phone',
  'type_email',
  'type_sms',
  'type_wifi',
  'type_contact',
  'type_geo',
  'type_text',
  'wifi_security',
  'wifi_hidden',
  'copy_ssid',
  'show_password',
  'hide_password',
];

const Map<String, Map<String, String>> _localStrings = {
  'en': {
    'call': 'Call',
    'gallery': 'Gallery',
    'scan_from_gallery': 'Scan from gallery',
    'flash_on': 'Flash on',
    'flash_off': 'Flash off',
    'flash_unavailable': 'No flash',
    'zoom': 'Zoom',
    'scan_hint': 'Point the camera at a QR code or barcode',
    'starting_camera': 'Starting camera…',
    'camera_permission_title': 'Camera permission needed',
    'camera_permission_body':
        'ScanView Pro needs the camera to scan codes. Allow camera access, or enable it later in your system settings. You can still scan an image from your gallery.',
    'camera_error_title': 'Camera unavailable',
    'camera_error_body':
        'The camera could not be started. It may be in use by another app. Try again, or scan an image from your gallery.',
    'camera_unsupported_title': 'No camera found',
    'camera_unsupported_body':
        'This device does not have a usable camera. You can still scan an image from your gallery.',
    'retry': 'Try again',
    'inventory_mode': 'Inventory',
    'single_mode': 'Single',
    'inventory': 'Inventory',
    'inventory_hint': 'Scan codes one after another to count them',
    'items': '{n} items',
    'unique_items': '{n} unique',
    'no_duplicates': 'Reject duplicates',
    'export_csv': 'Export CSV',
    'clear_list': 'Clear list',
    'list_empty': 'No items yet. Scan a code to start counting.',
    'added_item': 'Added · {n} items',
    'already_counted': 'Already counted — duplicate ignored',
    'view_list': 'View list',
    'remove_item': 'Remove item',
    'type_url': 'Website',
    'type_phone': 'Phone',
    'type_email': 'Email',
    'type_sms': 'SMS',
    'type_wifi': 'Wi-Fi',
    'type_contact': 'Contact',
    'type_geo': 'Location',
    'type_text': 'Text',
    'wifi_security': 'Security',
    'wifi_hidden': 'hidden network',
    'copy_ssid': 'Copy network name',
    'show_password': 'Show password',
    'hide_password': 'Hide password',
  },
  'ar': {
    'call': 'اتصال',
    'gallery': 'المعرض',
    'scan_from_gallery': 'مسح من المعرض',
    'flash_on': 'الفلاش يعمل',
    'flash_off': 'الفلاش متوقف',
    'flash_unavailable': 'لا فلاش',
    'zoom': 'التكبير',
    'scan_hint': 'وجّه الكاميرا نحو رمز QR أو باركود',
    'starting_camera': 'جارٍ تشغيل الكاميرا…',
    'camera_permission_title': 'يلزم إذن الكاميرا',
    'camera_permission_body':
        'يحتاج ScanView Pro إلى الكاميرا لمسح الرموز. اسمح بالوصول إلى الكاميرا، أو فعّله لاحقًا من إعدادات النظام. يمكنك أيضًا مسح صورة من المعرض.',
    'camera_error_title': 'الكاميرا غير متاحة',
    'camera_error_body':
        'تعذّر تشغيل الكاميرا، ربما تستعملها تطبيق آخر. حاول مجددًا، أو امسح صورة من المعرض.',
    'camera_unsupported_title': 'لا توجد كاميرا',
    'camera_unsupported_body':
        'لا يحتوي هذا الجهاز على كاميرا قابلة للاستعمال. يمكنك مسح صورة من المعرض.',
    'retry': 'حاول مجددًا',
    'inventory_mode': 'الجرد',
    'single_mode': 'فردي',
    'inventory': 'الجرد',
    'inventory_hint': 'امسح الرموز واحدًا تلو الآخر لعدّها',
    'items': '{n} عنصر',
    'unique_items': '{n} فريد',
    'no_duplicates': 'منع التكرار',
    'export_csv': 'تصدير CSV',
    'clear_list': 'مسح القائمة',
    'list_empty': 'لا عناصر بعد. امسح رمزًا لبدء العدّ.',
    'added_item': 'أُضيف · {n} عنصر',
    'already_counted': 'محسوب مسبقًا — تم تجاهل التكرار',
    'view_list': 'عرض القائمة',
    'remove_item': 'حذف العنصر',
    'type_url': 'موقع',
    'type_phone': 'هاتف',
    'type_email': 'بريد',
    'type_sms': 'رسالة SMS',
    'type_wifi': 'Wi-Fi',
    'type_contact': 'جهة اتصال',
    'type_geo': 'موقع',
    'type_text': 'نص',
    'wifi_security': 'الحماية',
    'wifi_hidden': 'شبكة مخفية',
    'copy_ssid': 'نسخ اسم الشبكة',
    'show_password': 'إظهار كلمة المرور',
    'hide_password': 'إخفاء كلمة المرور',
  },
  'fr': {
    'call': 'Appeler',
    'gallery': 'Galerie',
    'scan_from_gallery': 'Scanner depuis la galerie',
    'flash_on': 'Flash activé',
    'flash_off': 'Flash désactivé',
    'flash_unavailable': 'Pas de flash',
    'zoom': 'Zoom',
    'scan_hint': 'Pointez la caméra vers un QR code ou un code-barres',
    'starting_camera': 'Démarrage de la caméra…',
    'camera_permission_title': 'Autorisation caméra requise',
    'camera_permission_body':
        'ScanView Pro a besoin de la caméra pour scanner les codes. Autorisez l\'accès, ou activez-le plus tard dans les réglages du système. Vous pouvez aussi scanner une image de votre galerie.',
    'camera_error_title': 'Caméra indisponible',
    'camera_error_body':
        'La caméra n\'a pas pu démarrer. Elle est peut-être utilisée par une autre application. Réessayez, ou scannez une image de votre galerie.',
    'camera_unsupported_title': 'Aucune caméra trouvée',
    'camera_unsupported_body':
        'Cet appareil ne dispose pas d\'une caméra utilisable. Vous pouvez scanner une image de votre galerie.',
    'retry': 'Réessayer',
    'inventory_mode': 'Inventaire',
    'single_mode': 'Unique',
    'inventory': 'Inventaire',
    'inventory_hint': 'Scannez les codes les uns après les autres pour les compter',
    'items': '{n} articles',
    'unique_items': '{n} uniques',
    'no_duplicates': 'Refuser les doublons',
    'export_csv': 'Exporter CSV',
    'clear_list': 'Vider la liste',
    'list_empty': 'Aucun article. Scannez un code pour commencer le comptage.',
    'added_item': 'Ajouté · {n} articles',
    'already_counted': 'Déjà compté — doublon ignoré',
    'view_list': 'Voir la liste',
    'remove_item': 'Retirer l\'article',
    'type_url': 'Site web',
    'type_phone': 'Téléphone',
    'type_email': 'E-mail',
    'type_sms': 'SMS',
    'type_wifi': 'Wi-Fi',
    'type_contact': 'Contact',
    'type_geo': 'Position',
    'type_text': 'Texte',
    'wifi_security': 'Sécurité',
    'wifi_hidden': 'réseau masqué',
    'copy_ssid': 'Copier le nom du réseau',
    'show_password': 'Afficher le mot de passe',
    'hide_password': 'Masquer le mot de passe',
  },
};
