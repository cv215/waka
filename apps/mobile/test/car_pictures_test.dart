import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/car_pictures.dart';

void main() {
  test('the common cars of Cameroon get their picture, written in any usual way', () {
    expect(carPictureModel('Toyota Corolla'), 'toyota-corolla-2020');
    expect(carPictureModel('corolla'), 'toyota-corolla-2020', reason: 'the brand is optional');
    expect(carPictureModel('TOYOTA  YARIS'), 'toyota-yaris-2008');
    expect(carPictureModel('Toyota Vitz'), 'toyota-yaris-2008');
    expect(carPictureModel('Toyota RAV-4'), 'toyota-rav4-2021');
    expect(carPictureModel('Toyota Land Cruiser Prado'), 'toyota-prado-2013');
    expect(carPictureModel('Nissan X-Trail'), 'nissan-xtrail');
    expect(carPictureModel('Kia Rio'), 'kia-rio-2021');
    expect(carPictureModel('Peugeot 406'), 'peugeot-406');
    expect(carPictureModel('Mercedes-Benz Classe C'), 'mercedes-classe-c-2020');
    expect(carPictureModel('Mercedes C200'), 'mercedes-classe-c-2020');
    expect(carPictureModel('Mercedes E 250'), 'mercedes-classe-e-w212');
  });

  test('any other car keeps the drawing: a wrong model would mislead the passenger', () {
    expect(carPictureModel('Renault Clio'), isNull);
    expect(carPictureModel('Mario 406'), isNull, reason: '« 406 » means a Peugeot only with the brand');
    expect(carPictureModel('Mercedes Sprinter'), isNull);
    expect(carPictureModel('Hyundai Rioja'), isNull, reason: 'whole words only');
    expect(carPictureModel(null), isNull);
    expect(carPictureModel(''), isNull);
  });

  test('the colour the driver wrote picks the painted picture; an unknown colour keeps the drawing', () {
    expect(carPictureColour('Grise'), 'gris');
    expect(carPictureColour('blanche nacrée'), 'blanc');
    expect(carPictureColour('Dorée'), 'dore');
    expect(carPictureColour('ARGENTÉE'), 'argent');
    expect(carPictureColour('dark blue'), 'bleu');
    expect(carPictureColour('turquoise'), isNull);
    expect(carPictureColour(null), isNull);
  });

  test('a taxi wears the TAXI sign; the path never holds anything but known names', () {
    expect(carPicturePath('Toyota Corolla', 'Jaune', taxi: true), 'voitures/toyota-corolla-2020/jaune-taxi.webp');
    expect(carPicturePath('Toyota Corolla', 'Jaune', taxi: false), 'voitures/toyota-corolla-2020/jaune.webp');
    expect(carPicturePath('Toyota Corolla', 'turquoise', taxi: true), isNull);
    expect(carPicturePath('../../etc/passwd corolla', '../noir', taxi: false), 'voitures/toyota-corolla-2020/noir.webp');
  });

  test('the driver card reads the taxi flag, still understands an older server, and refuses a wrong type', () {
    final card = {'firstName': 'Paul', 'vehicle': 'Toyota Corolla', 'color': 'Jaune', 'plate': 'CE 318 TX', 'vehicleCondition': 3, 'taxi': true};
    expect(DriverCardView.parse(card).taxi, isTrue);
    expect(DriverCardView.parse({...card}..remove('taxi')).taxi, isFalse, reason: 'an older server sends no flag');
    expect(() => DriverCardView.parse({...card, 'taxi': 'yes'}), throwsFormatException);
    expect(() => DriverCardView.parse({...card, 'phone': '+237'}), throwsFormatException, reason: 'nothing more than expected');
  });

  testWidgets('without a picture, or while it cannot load, the drawing stays', (tester) async {
    const drawing = Text('dessin');
    await tester.pumpWidget(const MaterialApp(home: CarPicture(vehicle: 'Renault Clio', colour: 'Noire', taxi: false, fallback: drawing)));
    expect(find.text('dessin'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await tester.pumpWidget(MaterialApp(home: CarPicture(vehicle: 'Toyota Corolla', colour: 'Noire', taxi: true, fallback: drawing,
        base: Uri.parse('https://ouimoon.com/'))));
    final image = tester.widget<Image>(find.byType(Image));
    expect((image.image as NetworkImage).url, 'https://ouimoon.com/voitures/toyota-corolla-2020/noir-taxi.webp');
    expect(find.text('dessin'), findsOneWidget, reason: 'shown until the picture arrives (tests never reach the network)');
  });
}
