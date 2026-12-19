import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../identity/data/ride_models.dart';

/// Who gave the places of our own list and the French State's addresses of the Nord (IGN, open licence, 18 December 2026),
/// under the search results: their free licences ask for it (tools/lieux/README.md).
class PlaceSources extends StatelessWidget {
  const PlaceSources({super.key});

  /// Only for the places of our list and of the IGN: the server marks them.
  static bool due(List<PlaceSuggestion> places) =>
      places.any((place) => place.placeId.startsWith('ouimoon-') || place.placeId.startsWith('fr_'));

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(tr('Lieux : © contributeurs OpenStreetMap, Overture Maps, Foursquare, Wikidata, GeoNames, OMS ; en France : IGN, Base Adresse Nationale'),
        style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}
