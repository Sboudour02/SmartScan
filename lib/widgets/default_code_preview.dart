import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Clean default QR preview, same style as the owner's current app:
/// a large square QR centred in the white card — no logo in its centre,
/// no app name under it. The template name lives in its place below:
/// the highlighted template button and the input label. Shown while a
/// QR template is empty or invalid so the card is never empty; the
/// user's own content replaces it live in the same card. Export stays
/// disabled while only this default is shown.
class DefaultCodePreview extends StatelessWidget {
  const DefaultCodePreview({
    super.key,
    required this.size,
    this.foreground = Colors.black,
    this.background = Colors.white,
  });

  static const String playUrl =
      'https://play.google.com/store/apps/details?id=com.scanview.pro';

  final double size;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return QrImageView(
      data: playUrl,
      version: QrVersions.auto,
      size: size,
      backgroundColor: background,
      eyeStyle: QrEyeStyle(
        eyeShape: QrEyeShape.square,
        color: foreground,
      ),
      dataModuleStyle: QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: foreground,
      ),
    );
  }
}

/// Default preview for a barcode format, same style as the owner's
/// current app: QR and barcodes are different things, so an empty or
/// invalid barcode input shows a real barcode of that exact format —
/// wide lines with its digits/letters under them, PDF417 wide,
/// DataMatrix/Aztec square — built from the format's valid example.
/// Never a substitute QR, never an empty card, no logo, no app name.
/// The format name lives in its place below: the highlighted format
/// button and the "… Data" input label. Export stays disabled while
/// only this example is shown.
class DefaultBarcodePreview extends StatelessWidget {
  const DefaultBarcodePreview({
    super.key,
    required this.barcode,
    required this.example,
    required this.width,
    required this.height,
  });

  final Barcode barcode;

  /// A valid example payload for [barcode].
  final String example;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: BarcodeWidget(
        barcode: barcode,
        data: example,
        width: width,
        height: height,
        style: const TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.bold,
          letterSpacing: 2,
        ),
      ),
    );
  }
}
