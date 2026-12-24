import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:smartscan_app/utils/export_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('arabic labels pdf full rtl', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 200, 200),
        ui.Paint()..color = const ui.Color(0xFF0A2540));
    final img = await recorder.endRecording().toImage(200, 200);
    final png = (await img.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    final pdf = await ExportHelper.buildLabelsPdf(
      title: 'ملصقات المخزن (الدفعة 2):',
      items: [
        (pngBytes: png, label: 'الأول: منتج رقم 123!'),
        (pngBytes: png, label: 'الثاني: خصم 20% اليوم'),
        (pngBytes: png, label: 'الثالث: السعر 50 دج — SKU-123'),
        (pngBytes: png, label: 'الرابع (جديد): علبة تمر 1 كغ'),
      ],
    );
    expect(pdf.length, greaterThan(1000));
    await File('/tmp/arabic-rtl-batch.pdf').writeAsBytes(pdf);

    final single = await ExportHelper.buildLabelPdf(
      pngBytes: png,
      label: 'منتج رقم 123 (جديد)!',
      contentText: 'السعر: 50 دج، خصم 20% — الرمز SKU-123، الكمية 1 كغ.',
    );
    expect(single.length, greaterThan(1000));
    await File('/tmp/arabic-rtl-single.pdf').writeAsBytes(single);
  });
}
