import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'language_choice.dart';
import 'shown_while.dart';
import '../platform/browser_location.dart';

/// Founder, 12 December 2026: « le chauffeur scan et le passager a le QR code ». The QR code carries exactly what the
/// passenger would read out (his 6-digit boarding code) and the reservation it belongs to, nothing else: the server
/// checks the code as if it were typed, with the same limits on wrong attempts.
const _prefix = 'OUIMOON-BOARD:1:';
final _pattern = RegExp(r'^OUIMOON-BOARD:1:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):([0-9]{6})$');

/// What a boarding QR code says.
typedef BoardingScan = ({String reservationId, String code});

String boardingQrData(String reservationId, String code) => '$_prefix${reservationId.toLowerCase()}:$code';

/// The reservation and code of a boarding QR code, or null for any other text (a web address, another app's code).
BoardingScan? parseBoardingQr(String? raw) {
  final match = raw == null ? null : _pattern.firstMatch(raw.trim());
  return match == null ? null : (reservationId: match.group(1)!, code: match.group(2)!);
}

/// The passenger's QR code: always black on white with a quiet margin, whatever the theme, so every camera reads it.
class BoardingQr extends StatelessWidget {
  const BoardingQr({super.key, required this.reservationId, required this.code, this.size = 220});
  final String reservationId;
  final String code;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
      child: QrImageView(
        data: boardingQrData(reservationId, code),
        size: size,
        padding: EdgeInsets.zero,
        backgroundColor: Colors.white,
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Colors.black),
        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Colors.black),
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        semanticsLabel: tr('QR code d’embarquement'),
      ),
  );
}

/// Shows the passenger's QR code large, with the code underneath for a driver who types it. Closes by itself once the
/// driver no longer waits for it ([waiting] false: the passenger is in, or the trip is over).
Future<void> showBoardingQr(BuildContext context, {required String reservationId, required String code,
        required ValueListenable<bool> waiting}) =>
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (sheet) {
      final theme = Theme.of(sheet);
      final width = MediaQuery.sizeOf(sheet).width;
      return ShownWhile(waiting: waiting, child: SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Montre ce QR code au chauffeur'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center),
          const SizedBox(height: 16),
          BoardingQr(reservationId: reservationId, code: code, size: (width - 96).clamp(160, 280).toDouble()),
          const SizedBox(height: 16),
          Text(tr('Ou donne-lui ce code : {code}', {'code': code}), style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(tr('À montrer au chauffeur seulement, à personne d’autre.'),
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
        ]),
      )));
    });

/// Whether this device reads a QR code with its camera. An iPhone's browser has no reader of its own: the six digits are
/// asked at once there, rather than a camera that never answers (founder, 16 December 2026).
bool canScanQr = !kIsWeb || browserReadsQr;

/// Opens the camera until a boarding QR code is read; null when the driver goes back or the camera is not available.
Future<BoardingScan?> scanBoardingQr(BuildContext context) =>
    Navigator.of(context).push<BoardingScan>(MaterialPageRoute<BoardingScan>(builder: (_) => const BoardingScanPage()));

class BoardingScanPage extends StatefulWidget {
  const BoardingScanPage({super.key});

  @override
  State<BoardingScanPage> createState() => _BoardingScanPageState();
}

class _BoardingScanPageState extends State<BoardingScanPage> {
  late final MobileScannerController _controller;
  bool _done = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    // On the web, only the browser's own reader: no script fetched from another site.
    if (kIsWeb) MobileScannerPlatform.instance.setWebBarcodeReader(WebBarcodeReader.barcodeDetector);
    _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode], detectionSpeed: DetectionSpeed.noDuplicates);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _detected(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final scan = parseBoardingQr(barcode.rawValue);
      if (scan != null) {
        _done = true;
        Navigator.of(context).pop(scan);
        return;
      }
    }
    setState(() => _hint = tr('Ce n’est pas un QR code d’embarquement Ouimoon.'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text(tr('Scanner le QR code')), backgroundColor: Colors.black, foregroundColor: Colors.white),
      body: Stack(fit: StackFit.expand, children: [
        MobileScanner(
          controller: _controller,
          onDetect: _detected,
          errorBuilder: (context, error) => Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.no_photography_outlined, color: Colors.white, size: 40),
              const SizedBox(height: 12),
              Text(error.errorCode == MobileScannerErrorCode.permissionDenied
                      ? tr('La caméra est refusée. Autorise-la dans les réglages, ou saisis le code à 6 chiffres.')
                      : tr('La caméra n’est pas disponible ici. Saisis le code à 6 chiffres.'),
                  style: theme.textTheme.bodyLarge?.copyWith(color: Colors.white), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Saisir le code'))),
            ]),
          )),
        ),
        // The frame shows where to hold the passenger's phone.
        IgnorePointer(child: Center(child: Container(
          width: 240, height: 240,
          decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(20)),
        ))),
        Positioned(left: 24, right: 24, bottom: 32, child: Text(_hint ?? tr('Vise le QR code sur le téléphone du passager.'),
            style: theme.textTheme.titleMedium?.copyWith(color: Colors.white), textAlign: TextAlign.center)),
      ]),
    );
  }
}
