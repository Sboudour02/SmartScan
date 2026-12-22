import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class HistoryItem {
  final String id;

  /// 'QR', 'Barcode' or 'Scan'.
  final String type;
  final String content;

  /// Barcode symbology, e.g. 'Code 128' (barcode items only).
  final String? format;
  final DateTime timestamp;

  /// Optional user-chosen name for this entry.
  final String? label;
  final bool isFavorite;

  const HistoryItem({
    required this.id,
    required this.type,
    required this.content,
    this.format,
    required this.timestamp,
    this.label,
    this.isFavorite = false,
  });

  String get displayTitle =>
      (label != null && label!.trim().isNotEmpty) ? label!.trim() : content;

  HistoryItem copyWith({
    String? id,
    String? type,
    String? content,
    String? format,
    DateTime? timestamp,
    String? label,
    bool clearLabel = false,
    bool? isFavorite,
  }) {
    return HistoryItem(
      id: id ?? this.id,
      type: type ?? this.type,
      content: content ?? this.content,
      format: format ?? this.format,
      timestamp: timestamp ?? this.timestamp,
      label: clearLabel ? null : (label ?? this.label),
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'content': content,
        'format': format,
        'timestamp': timestamp.toIso8601String(),
        'label': label,
        'isFavorite': isFavorite,
      };

  factory HistoryItem.fromJson(Map<String, dynamic> json) => HistoryItem(
        id: json['id']?.toString() ??
            DateTime.now().millisecondsSinceEpoch.toString(),
        type: json['type']?.toString() ?? 'QR',
        content: json['content']?.toString() ?? '',
        format: json['format']?.toString(),
        timestamp:
            DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
                DateTime.now(),
        label: json['label']?.toString(),
        isFavorite: json['isFavorite'] == true,
      );
}

class HistoryManager {
  static const String _key = 'smartscan_history';

  /// Hard cap so SharedPreferences never grows without bound.
  static const int maxItems = 500;

  /// Scanned Wi-Fi payloads contain the network password in plain text.
  /// History is stored unencrypted in SharedPreferences, so sensitive
  /// payloads are never persisted (audit 2026-12-21). The scan result
  /// itself is still shown and the password can be copied from it.
  static bool _isSensitiveContent(String content) {
    return content.trim().toUpperCase().startsWith('WIFI:');
  }

  static SharedPreferences? _prefs;

  static Future<SharedPreferences> get _instance async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  static Future<List<HistoryItem>> getHistory() async {
    final prefs = await _instance;
    final String? data = prefs.getString(_key);
    if (data == null || data.isEmpty) return [];
    try {
      final decoded = jsonDecode(data);
      if (decoded is! List) return [];
      // Also drop sensitive entries saved by older versions.
      final items = decoded
          .whereType<Map>()
          .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e)))
          .where((item) => !_isSensitiveContent(item.content))
          .toList();
      items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return items.length > maxItems ? items.sublist(0, maxItems) : items;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<HistoryItem> history) async {
    final trimmed =
        history.length > maxItems ? history.sublist(0, maxItems) : history;
    final prefs = await _instance;
    await prefs.setString(
      _key,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }

  static Future<void> addHistory(HistoryItem item) async {
    if (_isSensitiveContent(item.content)) return;
    final history = await getHistory();

    // Re-scanning / re-generating the same code refreshes the existing
    // entry (keeping its name and favorite flag) instead of duplicating it.
    final existingIndex = history.indexWhere(
      (e) => e.type == item.type && e.content == item.content,
    );
    if (existingIndex >= 0) {
      final existing = history.removeAt(existingIndex);
      history.insert(
        0,
        existing.copyWith(
          format: item.format ?? existing.format,
          timestamp: item.timestamp,
        ),
      );
    } else {
      history.insert(0, item);
    }
    await _save(history);
  }

  /// Replaces the entry with the same id (rename, favorite, ...).
  static Future<void> updateHistoryItem(HistoryItem item) async {
    final history = await getHistory();
    final index = history.indexWhere((e) => e.id == item.id);
    if (index < 0) return;
    history[index] = item;
    await _save(history);
  }

  static Future<void> renameHistoryItem(String id, String? label) async {
    final history = await getHistory();
    final index = history.indexWhere((e) => e.id == id);
    if (index < 0) return;
    final trimmed = label?.trim();
    history[index] = (trimmed == null || trimmed.isEmpty)
        ? history[index].copyWith(clearLabel: true)
        : history[index].copyWith(label: trimmed);
    await _save(history);
  }

  static Future<void> setFavorite(String id, bool isFavorite) async {
    final history = await getHistory();
    final index = history.indexWhere((e) => e.id == id);
    if (index < 0) return;
    history[index] = history[index].copyWith(isFavorite: isFavorite);
    await _save(history);
  }

  static Future<void> clearHistory() async {
    final prefs = await _instance;
    await prefs.remove(_key);
  }

  static Future<void> deleteHistory(String id) async {
    final history = await getHistory();
    history.removeWhere((item) => item.id == id);
    await _save(history);
  }

  static Future<void> deleteSelectedHistory(List<String> ids) async {
    if (ids.isEmpty) return;
    final idSet = ids.toSet();
    final history = await getHistory();
    history.removeWhere((item) => idSet.contains(item.id));
    await _save(history);
  }
}
