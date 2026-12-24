import 'package:flutter_test/flutter_test.dart';
import 'package:smartscan_app/utils/content_parser.dart';
import 'package:smartscan_app/utils/history_manager.dart';

void main() {
  group('ContentParser', () {
    test('accepts https url', () {
      expect(ContentParser.isUrl('https://example.com'), isTrue);
      expect(ContentParser.safeLaunchUri('https://example.com'), isNotNull);
    });
    test('blocks javascript and user-info urls', () {
      expect(ContentParser.safeLaunchUri('javascript:alert(1)'), isNull);
      expect(ContentParser.safeLaunchUri('https://google.com@evil.example'), isNull);
    });
    test('redacts wifi password', () {
      final r = ContentParser.redactWifiPassword('WIFI:T:WPA;S:Home;P:secret;;');
      expect(r.contains('secret'), isFalse);
      expect(r.contains('Home'), isTrue);
    });
  });
  group('HistoryItem', () {
    test('json roundtrip keeps label and favorite', () {
      final item = HistoryItem.fromJson({
        'content': 'ABC', 'type': 'barcode', 'format': 'code128',
        'timestamp': '2026-12-22T20:00:00.000', 'label': 'Shelf', 'isFavorite': true,
      });
      expect(item.displayTitle, 'Shelf');
      expect(item.isFavorite, isTrue);
      expect(HistoryManager.maxItems, 500);
    });
  });
}
