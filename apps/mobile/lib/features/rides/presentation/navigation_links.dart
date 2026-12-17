/// Links that open the phone's maps app (Google Maps or Waze) for the driver, free.
library;

import 'package:url_launcher/url_launcher.dart';

import '../../identity/data/ride_models.dart';

/// Opens a navigation link in the phone's maps app (Google Maps or Waze); tests replace it.
typedef OpenLink = Future<bool> Function(Uri link);

Future<bool> openExternally(Uri link) async {
  try {
    return await launchUrl(link, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false; // no app for this link: the page says so
  }
}

/// Turn-by-turn guidance by the maps app the driver already has, free: the destination is filled in.
Uri googleMapsNavigation(RidePoint to) => Uri.https('www.google.com', '/maps/dir/', {
  'api': '1', 'destination': '${to.latitude},${to.longitude}', 'travelmode': 'driving', 'dir_action': 'navigate'});
/// The whole tour in Google Maps: every stop in order (waypoints), the last one as the destination.
Uri googleMapsTour(List<RidePoint> stops) => Uri.https('www.google.com', '/maps/dir/', {
  'api': '1', 'destination': '${stops.last.latitude},${stops.last.longitude}',
  if (stops.length > 1) 'waypoints': [for (final p in stops.take(stops.length - 1)) '${p.latitude},${p.longitude}'].join('|'),
  'travelmode': 'driving', 'dir_action': 'navigate'});
Uri wazeNavigation(RidePoint to) => Uri.https('waze.com', '/ul', {'ll': '${to.latitude},${to.longitude}', 'navigate': 'yes'});
