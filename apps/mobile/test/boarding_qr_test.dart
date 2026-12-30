import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:waka_mobile/core/presentation/boarding_qr.dart';

/// Founder, 12 December 2026: the driver scans the passenger's QR code instead of typing his 6-digit code.
void main() {
  const reservation = '1a4e4cf0-337d-411b-b0d3-259fc45d85bc';

  test('the QR code carries the reservation and the code, and nothing else is read as one', () {
    final scan = parseBoardingQr(boardingQrData(reservation.toUpperCase(), '628417'));
    expect(scan?.reservationId, reservation);
    expect(scan?.code, '628417');
    for (final other in ['628417', 'https://ouimoon.com', 'OUIMOON-BOARD:1:$reservation:62841', 'OUIMOON-BOARD:1:$reservation:6284170',
        'OUIMOON-BOARD:2:$reservation:628417', 'OUIMOON-BOARD:1:not-a-reservation:628417', 'OUIMOON-BOARD:1:$reservation:628417\nx', '']) {
      expect(parseBoardingQr(other), isNull, reason: other);
    }
    expect(parseBoardingQr(null), isNull);
  });

  testWidgets('the passenger sees a black-on-white QR code and the code under it', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(), home: Builder(builder: (context) => Scaffold(body: Center(
        child: FilledButton(onPressed: () => showBoardingQr(context, reservationId: reservation, code: '628417', waiting: ValueNotifier(true)), child: const Text('QR')))))));
    await tester.tap(find.text('QR'));
    await tester.pumpAndSettle();
    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(qr.backgroundColor, Colors.white);
    expect(find.textContaining('628417'), findsOneWidget);
    expect(find.bySemanticsLabel('QR code d’embarquement'), findsOneWidget);
  });
}
