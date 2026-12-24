import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../providers/locale_provider.dart';
import '../utils/export_helper.dart';
import '../utils/history_manager.dart';
import '../utils/localization.dart';
import '../utils/security_helper.dart';

enum _HistoryFilter { all, favorites, qr, barcode, scan }

class HistoryScreen extends StatefulWidget {
  final int refreshKey;
  const HistoryScreen({super.key, this.refreshKey = 0});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<HistoryItem> _history = [];
  final Set<String> _selectedIds = {};
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  _HistoryFilter _filter = _HistoryFilter.all;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshKey != oldWidget.refreshKey) _loadHistory();
  }

  Future<void> _loadHistory() async {
    final history = await HistoryManager.getHistory();
    if (!mounted) return;
    setState(() {
      _history = history;
      _selectedIds.retainWhere((id) => history.any((item) => item.id == id));
      _isLoading = false;
    });
  }

  List<HistoryItem> get _visibleItems {
    final query = _query.trim().toLowerCase();
    return _history.where((item) {
      final matchesFilter = switch (_filter) {
        _HistoryFilter.all => true,
        _HistoryFilter.favorites => item.isFavorite,
        _HistoryFilter.qr => item.type == 'QR',
        _HistoryFilter.barcode => item.type == 'Barcode',
        _HistoryFilter.scan => item.type == 'Scan',
      };
      if (!matchesFilter) return false;
      if (query.isEmpty) return true;
      return item.content.toLowerCase().contains(query) ||
          (item.label?.toLowerCase().contains(query) ?? false) ||
          (item.format?.toLowerCase().contains(query) ?? false) ||
          item.type.toLowerCase().contains(query);
    }).toList();
  }

  String _loc(String key) => AppLocalizations.of(context, key);

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyItem(HistoryItem item) async {
    await Clipboard.setData(ClipboardData(text: item.content));
    _showMessage(_loc('copied'));
  }

  Future<void> _shareItem(HistoryItem item) async {
    await SharePlus.instance.share(ShareParams(text: item.content));
  }

  Future<void> _toggleFavorite(HistoryItem item) async {
    await HistoryManager.setFavorite(item.id, !item.isFavorite);
    await _loadHistory();
  }

  Future<void> _renameItem(HistoryItem item) async {
    final controller = TextEditingController(text: item.label ?? '');
    final result = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_loc('rename_item')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(hintText: _loc('name_hint')),
          onSubmitted: (value) => Navigator.pop(ctx, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_loc('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(_loc('save')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null) return;
    await HistoryManager.renameHistoryItem(item.id, result);
    await _loadHistory();
  }

  Future<void> _deleteItem(HistoryItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_loc('delete_item')),
        content: Text(_loc('delete_item_msg')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_loc('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            child: Text(_loc('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await HistoryManager.deleteHistory(item.id);
    await _loadHistory();
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_loc('clear_history_title')),
        content: Text(_loc('clear_history_msg')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_loc('cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            child: Text(_loc('confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await HistoryManager.clearHistory();
    await _loadHistory();
  }

  void _toggleSelection(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) _selectedIds.add(id);
    });
  }

  Future<void> _deleteSelected() async {
    await HistoryManager.deleteSelectedHistory(_selectedIds.toList());
    if (!mounted) return;
    setState(_selectedIds.clear);
    await _loadHistory();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_history.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.history,
              size: 80,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text(
              _loc('history_empty'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 18,
              ),
            ),
          ],
        ),
      );
    }

    final visible = _visibleItems;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _searchController,
            onChanged: (value) => setState(() => _query = value),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: _loc('search_history'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: _loc('clear'),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              _filterChip(_HistoryFilter.all, _loc('filter_all')),
              _filterChip(_HistoryFilter.favorites, _loc('favorites')),
              _filterChip(_HistoryFilter.qr, _loc('qr_code')),
              _filterChip(_HistoryFilter.barcode, _loc('barcode_label')),
              _filterChip(_HistoryFilter.scan, _loc('scanned')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8),
                  child: Text(
                    '${visible.length} ${_loc('items_found')}',
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (_selectedIds.isNotEmpty) ...[
                TextButton.icon(
                  onPressed: () => setState(_selectedIds.clear),
                  icon: const Icon(Icons.close),
                  label: Text(_loc('clear')),
                ),
                TextButton.icon(
                  onPressed: _deleteSelected,
                  icon: Icon(
                    Icons.delete,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  label: Text(
                    '${_loc('delete_selected')} (${_selectedIds.length})',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ] else
                TextButton.icon(
                  onPressed: _clearHistory,
                  icon: Icon(
                    Icons.delete_sweep,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  label: Text(
                    _loc('clear'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.search_off,
                        size: 64,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(_loc('no_results')),
                    ],
                  ),
                )
              : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) =>
                      _buildItemTile(visible[index]),
                ),
        ),
      ],
    );
  }

  Widget _filterChip(_HistoryFilter filter, String label) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: _filter == filter,
        onSelected: (_) => setState(() => _filter = filter),
      ),
    );
  }

  IconData _typeIcon(HistoryItem item) => switch (item.type) {
        'QR' => Icons.qr_code_2,
        'Barcode' => Icons.view_column,
        _ => Icons.document_scanner,
      };

  String _typeLabel(HistoryItem item) => switch (item.type) {
        'QR' => _loc('qr_code'),
        'Barcode' => _loc('barcode_label'),
        _ => _loc('scanned'),
      };

  Widget _buildItemTile(HistoryItem item) {
    final scheme = Theme.of(context).colorScheme;
    final isSelected = _selectedIds.contains(item.id);
    final hasLabel = item.label != null && item.label!.trim().isNotEmpty;
    final stamp = item.timestamp;
    final date =
        '${stamp.day}/${stamp.month}/${stamp.year % 100} '
        '${stamp.hour.toString().padLeft(2, '0')}:'
        '${stamp.minute.toString().padLeft(2, '0')}';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      color: isSelected ? scheme.primaryContainer.withValues(alpha: 0.45) : null,
      child: ListTile(
        onTap: () {
          if (_selectedIds.isNotEmpty) {
            _toggleSelection(item.id);
          } else {
            _showHistoryItemDialog(item);
          }
        },
        onLongPress: () => _toggleSelection(item.id),
        leading: _selectedIds.isNotEmpty
            ? Checkbox(
                value: isSelected,
                onChanged: (_) => _toggleSelection(item.id),
              )
            : CircleAvatar(
                backgroundColor: scheme.primary.withValues(alpha: 0.12),
                child: Icon(_typeIcon(item), color: scheme.primary),
              ),
        title: Text(
          item.displayTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: hasLabel ? const TextStyle(fontWeight: FontWeight.w700) : null,
        ),
        subtitle: Text(
          [
            if (hasLabel) item.content,
            '${_typeLabel(item)}'
                '${item.format != null ? ' (${item.format})' : ''} · $date',
          ].join('\n'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        isThreeLine: hasLabel,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                item.isFavorite ? Icons.star : Icons.star_border,
                color: item.isFavorite ? Colors.amber.shade700 : null,
              ),
              tooltip: item.isFavorite
                  ? _loc('remove_favorite')
                  : _loc('add_favorite'),
              onPressed: () => _toggleFavorite(item),
            ),
            PopupMenuButton<String>(
              tooltip: _loc('actions'),
              onSelected: (action) {
                switch (action) {
                  case 'copy':
                    _copyItem(item);
                  case 'share':
                    _shareItem(item);
                  case 'rename':
                    _renameItem(item);
                  case 'delete':
                    _deleteItem(item);
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'copy',
                  child: ListTile(
                    leading: const Icon(Icons.copy),
                    title: Text(_loc('copy')),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: 'share',
                  child: ListTile(
                    leading: const Icon(Icons.share),
                    title: Text(_loc('share')),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: 'rename',
                  child: ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: Text(_loc('rename')),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline, color: scheme.error),
                    title: Text(
                      _loc('delete'),
                      style: TextStyle(color: scheme.error),
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showHistoryItemDialog(HistoryItem item) async {
    if (SecurityHelper.containsSensitiveData(item.content)) {
      final langCode =
          Provider.of<LocaleProvider>(context, listen: false)
              .locale
              .languageCode;
      final shouldDelete =
          await SecurityHelper.showSensitiveDataHistoryWarning(
        context,
        langCode: langCode,
      );
      if (shouldDelete) {
        await HistoryManager.deleteHistory(item.id);
        await _loadHistory();
        return;
      }
    }
    if (!mounted) return;

    final boundaryKey = GlobalKey();
    // Scanned codes are shown as QR unless we know their symbology.
    final showAsQr = item.type != 'Barcode';

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        String loc(String key) => AppLocalizations.of(dialogContext, key);
        return AlertDialog(
          title: Text(
            item.label != null && item.label!.trim().isNotEmpty
                ? item.label!.trim()
                : _typeLabel(item),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RepaintBoundary(
                  key: boundaryKey,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    color: Colors.white,
                    child: showAsQr
                        ? QrImageView(data: item.content, size: 200)
                        : BarcodeWidget(
                            data: item.content,
                            barcode: _getBarcodeFormat(item.format),
                            width: 220,
                            height: 100,
                            style: const TextStyle(fontSize: 14),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                SelectableText(item.content, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _copyItem(item),
                      icon: const Icon(Icons.copy),
                      label: Text(loc('copy')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _shareItem(item),
                      icon: const Icon(Icons.share),
                      label: Text(loc('share')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.pop(dialogContext);
                        await _renameItem(item);
                      },
                      icon: const Icon(Icons.edit_outlined),
                      label: Text(loc('rename')),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(loc('close')),
            ),
            ElevatedButton.icon(
              onPressed: () {
                ExportHelper.showExportDialog(
                  context: context,
                  boundaryKey: boundaryKey,
                  fileName: 'history_${item.type.toLowerCase()}',
                ).then((_) {
                  if (dialogContext.mounted &&
                      Navigator.canPop(dialogContext)) {
                    Navigator.pop(dialogContext);
                  }
                });
              },
              icon: const Icon(Icons.download),
              label: Text(loc('export')),
            ),
          ],
        );
      },
    );
  }

  Barcode _getBarcodeFormat(String? formatStr) {
    switch (formatStr) {
      case 'BarcodeType.CodeEAN13':
      case 'EAN_13':
      case 'EAN 13':
      case 'EAN-13':
        return Barcode.ean13();
      case 'BarcodeType.CodeEAN8':
      case 'EAN_8':
      case 'EAN 8':
      case 'EAN-8':
        return Barcode.ean8();
      case 'BarcodeType.CodeUPCA':
      case 'UPC_A':
      case 'UPC A':
      case 'UPC-A':
        return Barcode.upcA();
      case 'BarcodeType.CodeUPCE':
      case 'UPC_E':
      case 'UPC E':
      case 'UPC-E':
        return Barcode.upcE();
      case 'BarcodeType.Code39':
      case 'CODE_39':
      case 'Code 39':
        return Barcode.code39();
      case 'BarcodeType.Code93':
      case 'CODE_93':
      case 'Code 93':
        return Barcode.code93();
      case 'BarcodeType.CodeCodabar':
      case 'CODABAR':
      case 'Codabar':
        return Barcode.codabar();
      case 'BarcodeType.CodeITF':
      case 'ITF':
        return Barcode.itf();
      case 'BarcodeType.DataMatrix':
      case 'DATA_MATRIX':
      case 'Data Matrix':
        return Barcode.dataMatrix();
      case 'BarcodeType.Aztec':
      case 'AZTEC':
      case 'Aztec':
        return Barcode.aztec();
      case 'BarcodeType.PDF417':
      case 'PDF_417':
      case 'PDF417':
        return Barcode.pdf417();
      case 'BarcodeType.Code128':
      case 'CODE_128':
      case 'Code 128':
      default:
        return Barcode.code128();
    }
  }
}
