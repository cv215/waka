import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/config/local_api_configuration.dart';
import '../../../core/presentation/language_choice.dart';

/// Founder, 11 December 2026: the client sees the real car coming for him, in 3D and in its colour, as in the big ride
/// apps; a taxi wears the TAXI sign on its roof. The pictures are rendered from CC BY models (credits on
/// /voitures-credits.html) and served by the website, never packed in the app: each one is loaded only when needed.
///
/// Only the most common cars in Cameroon have a picture. Any other car, or a colour the app does not know, keeps the
/// drawing: a wrong model would mislead the passenger looking for his car at the kerb.

/// The keys of the cars rendered, and the words that name them (the brand is optional: « Corolla » is enough).
const _models = <String, List<String>>{
  'toyota-yaris-2008': ['yaris', 'vitz'],
  'toyota-corolla-2020': ['corolla'],
  'toyota-camry-2020': ['camry'],
  'toyota-rav4-2021': ['rav4', 'rav 4'],
  'toyota-highlander-2020': ['highlander'],
  'toyota-prado-2013': ['prado', 'land cruiser', 'landcruiser'],
  'toyota-hilux-2022': ['hilux'],
  'nissan-sunny-2000': ['sunny'],
  'nissan-xtrail': ['x trail', 'xtrail'],
  'honda-civic': ['civic'],
  'hyundai-accent-2013': ['accent'],
  'hyundai-elantra-2005': ['elantra'],
  'hyundai-tucson-2015': ['tucson'],
  'kia-picanto-2012': ['picanto'],
  'kia-rio-2021': ['rio'],
  'kia-sportage-2012': ['sportage'],
  'peugeot-307-2008': ['307'],
  'peugeot-406': ['406'],
  'suzuki-swift-2004': ['swift'],
  'ford-focus': ['focus'],
};

/// The colour words a driver writes, as the names of the rendered colours (the 14 colours of [carPaint]).
const _colours = <String, String>{
  'blanc': 'blanc', 'blanche': 'blanc', 'noir': 'noir', 'noire': 'noir', 'gris': 'gris', 'grise': 'gris',
  'argent': 'argent', 'argente': 'argent', 'argentee': 'argent', 'rouge': 'rouge', 'bordeaux': 'bordeaux',
  'bleu': 'bleu', 'bleue': 'bleu', 'vert': 'vert', 'verte': 'vert', 'jaune': 'jaune', 'orange': 'orange',
  'marron': 'marron', 'brun': 'marron', 'brune': 'marron', 'beige': 'beige', 'dore': 'dore', 'doree': 'dore',
  'violet': 'violet', 'violette': 'violet',
  // English, for drivers who use the app in English.
  'white': 'blanc', 'black': 'noir', 'grey': 'gris', 'gray': 'gris', 'silver': 'argent', 'red': 'rouge',
  'blue': 'bleu', 'green': 'vert', 'yellow': 'jaune', 'brown': 'marron', 'gold': 'dore', 'purple': 'violet',
};

const _inEnglish = {'white', 'black', 'grey', 'gray', 'silver', 'red', 'blue', 'green', 'yellow', 'brown', 'gold', 'purple'};

/// The colour in the reader's language: « Jaune » and « Yellow » are the same car. A word already in his language
/// (« Grise »), two words or an unknown one (« bleu nuit ») stay as the driver wrote them.
String? carColourName(String? written) {
  final word = _plain(written ?? '').trim();
  return _inEnglish.contains(word) == (appLanguage.value == AppLanguage.en) ? written : _translated(_colours[word]) ?? written;
}

String? _translated(String? colour) => switch (colour) {
  'blanc' => tr('Blanc'), 'noir' => tr('Noir'), 'gris' => tr('Gris'), 'argent' => tr('Argenté'), 'rouge' => tr('Rouge'),
  'bordeaux' => tr('Bordeaux'), 'bleu' => tr('Bleu'), 'vert' => tr('Vert'), 'jaune' => tr('Jaune'), 'orange' => tr('Orange'),
  'marron' => tr('Marron'), 'beige' => tr('Beige'), 'dore' => tr('Doré'), 'violet' => tr('Violet'),
  _ => null,
};

/// Lower case, accents removed, anything but letters and digits as one space.
String _plain(String text) {
  const from = 'àâäáãçéèêëíìîïñóòôöõúùûüÿ', to = 'aaaaaceeeeiiiinooooouuuuy';
  final buffer = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    final index = from.indexOf(char);
    buffer.write(index >= 0 ? to[index] : (RegExp(r'[a-z0-9]').hasMatch(char) ? char : ' '));
  }
  return ' ${buffer.toString().split(' ').where((w) => w.isNotEmpty).join(' ')} ';
}

/// The rendered car for « Marque Modèle » as the driver declared it, or null.
String? carPictureModel(String? vehicle) {
  if (vehicle == null) return null;
  final text = _plain(vehicle);
  // Mercedes: « Classe C », « C 200 », « C-Class »... only with the brand, the letters alone mean nothing.
  if (text.contains(' mercedes ') || text.contains(' benz ')) {
    if (RegExp(r' (classe|class|klasse) c | c (class|klasse) | c ?(180|200|220|250|300) ').hasMatch(text)) {
      return 'mercedes-classe-c-2020';
    }
    if (RegExp(r' (classe|class|klasse) e | e (class|klasse) | e ?(200|220|250|300|350) | w ?212 ').hasMatch(text)) {
      return 'mercedes-classe-e-w212';
    }
    return null;
  }
  // « 307 » or « 406 » alone could be anything: only with Peugeot.
  final peugeot = text.contains(' peugeot ');
  for (final entry in _models.entries) {
    if (entry.key.startsWith('peugeot') && !peugeot) continue;
    for (final word in entry.value) {
      if (text.contains(' $word ')) return entry.key;
    }
  }
  return null;
}

/// The rendered colour for the colour the driver wrote (the first colour word counts), or null.
String? carPictureColour(String? written) {
  if (written == null) return null;
  for (final word in _plain(written).trim().split(' ')) {
    final colour = _colours[word];
    if (colour != null) return colour;
  }
  return null;
}

/// The picture's path on the website, `voitures/<model>/<colour>[-taxi].webp`, or null when there is none.
String? carPicturePath(String? vehicle, String? colour, {required bool taxi}) {
  final model = carPictureModel(vehicle), paint = carPictureColour(colour);
  if (model == null || paint == null) return null;
  return 'voitures/$model/$paint${taxi ? '-taxi' : ''}.webp';
}

/// Where the website is: the page's own address on the web, the server's address in the Android app; null without one.
Uri? carPicturesBase() => kIsWeb ? Uri.base : LocalApiConfiguration.fromDefines().baseUri;

/// The car in 3D when there is a picture for it, otherwise [fallback] (the drawing), also while it loads or if it fails.
class CarPicture extends StatelessWidget {
  const CarPicture({super.key, required this.vehicle, required this.colour, required this.taxi, required this.fallback, this.base});
  final String? vehicle, colour;
  final bool taxi;
  final Widget fallback;
  /// For tests; by default [carPicturesBase].
  final Uri? base;

  @override
  Widget build(BuildContext context) {
    final path = carPicturePath(vehicle, colour, taxi: taxi);
    final root = base ?? carPicturesBase();
    if (path == null || root == null) return fallback;
    return Image.network(
      root.resolve('/$path').toString(),
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: [vehicle, if (colour != null) carColourName(colour!)].whereType<String>().join(' '),
      frameBuilder: (context, child, frame, synchronous) => synchronous || frame != null ? child : fallback,
      errorBuilder: (context, error, stack) => fallback,
    );
  }
}
