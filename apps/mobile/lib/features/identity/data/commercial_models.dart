import 'vehicle_photo_models.dart';

/// K92 (founder, 24 December 2026): a commercial's code has six characters of the referral alphabet; a sponsor's has eight.
/// Since K119 (1 January 2027) the commercials are « prospecteurs »: same codes, and clients are counted too, apart.
final commercialCodePattern = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$');

/// The answers to « Comment as-tu connu Ouimoon ? », as the server names them.
const welcomeSources = ['COMMERCIAL', 'FRIEND', 'DRIVER', 'FLYER', 'SOCIAL', 'SEARCH', 'OTHER', 'SKIPPED'];
/// The door somebody comes through: each has its own last moment to give the code.
enum CodeSide {
  driver('DRIVER'),
  client('CLIENT');

  const CodeSide(this.wire);
  final String wire;
}

const _cities = {'YAOUNDE', 'DOUALA', 'OTHER'};

Map<String, dynamic> _exact(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> || value.length != fields.length || !value.keys.every(fields.contains)) {
    throw const FormatException();
  }
  return value;
}

String _name(Object? value) =>
    value is String && value.trim().isNotEmpty && value.length <= 60 ? value : throw const FormatException();

T _read<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }
}

/// [ask]: the question waits for this account. [commercial]: who signed the person up (« Emile M. »), or null.
/// [codeOpen]: a prospector's code can still be given by a driver: none yet, no sponsor, and no file ever sent. [clientOpen]:
/// and by a client, before a first ride or trip; the same as [codeOpen] from a server of before K119.
class WelcomeView {
  const WelcomeView({required this.ask, this.commercial, required this.codeOpen, bool? clientOpen}) : clientOpen = clientOpen ?? codeOpen;
  final bool ask, codeOpen, clientOpen;
  final String? commercial;

  bool openFor(CodeSide side) => side == CodeSide.client ? clientOpen : codeOpen;

  static WelcomeView parse(Object? value) => _read(() {
    final m = _exact(value, {'ask', 'source', 'commercial', 'codeOpen', if (value is Map && value.containsKey('clientOpen')) 'clientOpen'});
    final source = m['source'], commercial = m['commercial'];
    if (m['ask'] is! bool || m['codeOpen'] is! bool || (source != null && !welcomeSources.contains(source))) throw const FormatException();
    if (m.containsKey('clientOpen') && m['clientOpen'] is! bool) throw const FormatException();
    return WelcomeView(ask: m['ask'] as bool, commercial: commercial == null ? null : _name(commercial), codeOpen: m['codeOpen'] as bool,
        clientOpen: m['clientOpen'] as bool?);
  });
}

/// Whose code it is, shown before it is kept for good. [city]: YAOUNDE, DOUALA or OTHER.
class CommercialName {
  const CommercialName(this.name, this.city);
  final String name, city;

  static CommercialName parse(Object? value) => _read(() {
    final m = _exact(value, {'name', 'city'});
    if (!_cities.contains(m['city'])) throw const FormatException();
    return CommercialName(_name(m['name']), m['city'] as String);
  });
}

/// The commercial kept for this account: his short name.
String parseCommercialLink(Object? value) => _read(() {
  final m = _exact(value, {'name', 'attachedAt', 'created'});
  if (m['created'] is! bool || m['attachedAt'] is! String) throw const FormatException();
  return _name(m['name']);
});
