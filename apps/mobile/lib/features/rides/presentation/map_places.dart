// The names of our own list written on the clients' map (founder, 16 December 2026: « rends le meilleur que google avec
// le plus de nom de lieu représenté »). The server gives them square by square (PlaceTiles), the main ones first.
part of 'city_ride_page.dart';

const placesLayer = 'ouimoon-lieux';

/// Each kind of place: its drawing and its colour. Towns, districts and villages have a name only.
const placeKinds = <String, (IconData, Color)>{
  'sante': (Icons.local_hospital, Color(0xFFD64545)),
  'pharmacie': (Icons.local_pharmacy, Color(0xFF1E8E5A)),
  'ecole': (Icons.school, Color(0xFF8A6A3B)),
  'marche': (Icons.storefront, Color(0xFFC77700)),
  'station': (Icons.local_gas_station, Color(0xFF3F6FB5)),
  'banque': (Icons.account_balance, Color(0xFF4A5D7A)),
  'culte': (Icons.church, Color(0xFF6B7280)),
  'hotel': (Icons.hotel, Color(0xFF7A4FB0)),
  'resto': (Icons.restaurant, Color(0xFFC2622D)),
  'transport': (Icons.directions_bus, Color(0xFF2B7A9B)),
  'carrefour': (Icons.alt_route, Color(0xFF374151)),
  'etat': (Icons.flag, Color(0xFF4B5563)),
  'loisir': (Icons.park, Color(0xFF3C8D40)),
  'commerce': (Icons.shopping_bag, Color(0xFF5B7FA6)),
  'lieu': (Icons.place, Color(0xFF6B7280)),
};

Map<String, Object> placesSource(Uri site) => {
  'type': 'vector',
  'tiles': ['${site.origin}/api/v1/public/map-places/{z}/{x}/{y}'],
  'minzoom': 11,
  'maxzoom': 16,
  // What the « i » of the map lists, beside the streets' own sources.
  // OpenStreetMap is already named by the streets' own sources (OpenFreeMap): a second time would only lengthen the line.
  'attribution': 'Overture Maps, Foursquare, Wikidata, GeoNames, OMS',
};

const _areas = ['ville', 'quartier', 'village'];

/// The names: the main places first when there is no room for all, and around their drawing wherever there is room.
Map<String, Object> placesNames({required bool night}) => {
  'id': placesLayer, 'source': placesLayer, 'source-layer': 'lieux', 'type': 'symbol', 'minzoom': 11.5,
  // Under the streets' own names: the streets and the districts keep their place, ours take all the room that is left.
  'slot': 'middle',
  'layout': {
    'text-field': ['get', 'nom'],
    'text-font': ['DIN Pro Medium', 'Arial Unicode MS Regular'],
    'text-size': ['interpolate', ['linear'], ['zoom'],
      12, ['match', ['get', 'genre'], _areas, 12, 10.5],
      17, ['match', ['get', 'genre'], _areas, 16, 13]],
    'text-max-width': 8,
    'text-line-height': 1.1,
    'text-padding': 1,
    'text-variable-anchor': ['top', 'left', 'right', 'bottom'],
    'text-radial-offset': ['match', ['get', 'genre'], _areas, 0, 0.95],
    'text-justify': 'auto',
    'icon-image': ['match', ['get', 'genre'], _areas, '', ['concat', 'lieu-', ['get', 'genre']]],
    'icon-size': ['interpolate', ['linear'], ['zoom'], 12, 0.7, 17, 1],
    'icon-padding': 1,
    'symbol-sort-key': ['-', 0, ['get', 'rang']],
  },
  'paint': placesPaint(night: night),
};

String _hex(Color colour) => '#${(colour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Each name in the colour of its kind, lighter at night, with a thin edge that keeps it readable over the streets.
Map<String, Object> placesPaint({required bool night}) {
  Color seen(Color c) => night ? Color.lerp(c, Colors.white, 0.6)! : Color.lerp(c, Colors.black, 0.25)!;
  final plain = night ? '#d9dbe1' : '#3d4148';
  return {
    'text-color': ['match', ['get', 'genre'],
      for (final MapEntry(key: kind, value: (_, colour)) in placeKinds.entries) ...[kind, _hex(seen(colour))],
      plain],
    'text-halo-color': night ? '#1b1d24' : '#ffffff',
    'text-halo-width': 1.2,
    'text-emissive-strength': 1,
    'icon-emissive-strength': 1,
  };
}

/// A round mark of 40 points: the kind's drawing in white on its colour.
void paintPlace(Canvas canvas, IconData icon, Color colour) {
  const centre = Offset(20, 20);
  canvas.drawCircle(centre, 19, Paint()..color = Colors.white);
  canvas.drawCircle(centre, 17, Paint()..color = colour);
  final drawing = TextPainter(textDirection: TextDirection.ltr, text: TextSpan(text: String.fromCharCode(icon.codePoint),
      style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 24, color: Colors.white)))..layout();
  drawing.paint(canvas, centre - drawing.size.center(Offset.zero));
  drawing.dispose();
}
