import 'package:flutter/widgets.dart' show Characters;

import 'models.dart';
import 'review_reasons.dart' show documentNames;

/// The two lots (founder, 26 December 2026, K101), as the server names them.
const filedLots = {'drivers': 'Chauffeurs', 'clients': 'Clients'};
final filedCityPattern = RegExp(r'^[A-Z][A-Z0-9_]{1,39}$');
const unknownCity = 'INCONNUE';

Never _bad() => throw const ResponseShapeError();
int _count(Object? value) => value is int && value >= 0 && value <= 100000000 ? value : _bad();
String _text(Object? value, int most) => value is String && value.trim().isNotEmpty && value.length <= most ? value : _bad();
String? _name(Object? value) => value == null ? null : _text(value, 300);
bool _bool(Object? value) => value is bool ? value : _bad();
String _lot(Object? value) => value is String && filedLots.containsKey(value) ? value : _bad();
String _city(Object? value) => value is String && filedCityPattern.hasMatch(value) ? value : _bad();
List<Object?> _list(Object? value, int most) => value is List && value.length <= most ? value : _bad();

/// One town of one lot.
class FiledFolder {
  const FiledFolder(this.lot, this.city, this.label, this.people, this.documents);
  final String lot, city, label;
  final int people, documents;

  static List<FiledFolder> parseList(Object? value) {
    final seen = <String>{};
    return List.unmodifiable(_list(exact(value, {'folders'})['folders'], 500).map((item) {
      final m = exact(item, {'lot', 'city', 'label', 'people', 'documents'});
      final folder = FiledFolder(_lot(m['lot']), _city(m['city']), _text(m['label'], 80), _count(m['people']), _count(m['documents']));
      return seen.add('${folder.lot}/${folder.city}') ? folder : _bad();
    }));
  }
}

/// One person of a town: how many documents, how many wait or were refused.
class FiledPerson {
  const FiledPerson(this.accountId, this.name, this.documents, this.waiting, this.refused, this.lastSentAt);
  final String accountId;
  final String? name;
  final int documents, waiting, refused;
  final DateTime lastSentAt;
}

class FiledPeople {
  const FiledPeople(this.people, this.more);
  /// What the server returns at most.
  static const listed = 500;
  final List<FiledPerson> people;
  final bool more;

  factory FiledPeople.parse(Object? value) {
    final root = exact(value, {'people', 'more'}), seen = <String>{};
    return FiledPeople(List.unmodifiable(_list(root['people'], listed).map((item) {
      final m = exact(item, {'accountId', 'name', 'documents', 'waiting', 'refused', 'lastSentAt'});
      final id = uuid(m['accountId']);
      if (!seen.add(id)) _bad();
      return FiledPerson(id, _name(m['name']), _count(m['documents']), _count(m['waiting']), _count(m['refused']), instant(m['lastSentAt']));
    })), _bool(root['more']));
  }
}

/// [replaced]: by the person, before anybody examined it.
enum FiledState {
  accepted('Validé', 'validé'), refused('Refusé', 'refusé'), waiting('En attente', 'en attente'), replaced('Remplacé', 'remplacé');
  const FiledState(this.label, this.inFileName);
  final String label, inFileName;
}

class FiledDocument {
  const FiledDocument(this.id, this.kind, this.code, this.label, this.state, this.sentAt, this.decidedAt, this.validUntil, this.current,
      this.available, this.extension);
  /// [kind]: document, photo or video. [extension]: jpg, mp4 or webm.
  final String id, kind, code, label, extension;
  final FiledState state;
  final DateTime sentAt;
  final DateTime? decidedAt, validUntil;
  /// [available]: its content is still kept (a video goes 30 days after its decision, its line stays).
  final bool current, available;

  bool get isVideo => kind == 'video';
  /// The catalogue's name when it is short; a long one (« … en cours de validité couvrant le transport… ») gives way to the
  /// short name the rest of the administration uses, so that a line and a file name stay readable.
  String get name => kind == 'document' && label.length > 40 ? documentNames[code] ?? label : label;
}

/// Every document of one person, the latest first.
class FiledSheet {
  const FiledSheet(this.accountId, this.name, this.lot, this.city, this.cityLabel, this.documents);
  final String accountId, lot, city, cityLabel;
  final String? name;
  final List<FiledDocument> documents;

  factory FiledSheet.parse(Object? value) {
    final root = exact(value, {'accountId', 'name', 'lot', 'city', 'cityLabel', 'documents'}), seen = <String>{};
    return FiledSheet(uuid(root['accountId']), _name(root['name']), _lot(root['lot']), _city(root['city']), _text(root['cityLabel'], 80),
        List.unmodifiable(_list(root['documents'], 500).map((item) {
      final m = exact(item, {'id', 'kind', 'code', 'label', 'state', 'sentAt', 'decidedAt', 'validUntil', 'current', 'available', 'extension'});
      final id = uuid(m['id']), kind = m['kind'], code = m['code'], extension = m['extension'], state = FiledState.values.asNameMap()[m['state']];
      if (kind is! String || code is! String || extension is! String || state == null || !reasonPattern.hasMatch(code) || !seen.add(id) ||
          !(kind == 'video' ? const {'mp4', 'webm'} : const {'jpg'}).contains(extension) || !const {'document', 'photo', 'video'}.contains(kind)) {
        _bad();
      }
      return FiledDocument(id, kind, code, _text(m['label'], 300), state, instant(m['sentAt']), optionalInstant(m['decidedAt']),
          day(m['validUntil']), _bool(m['current']), _bool(m['available']), extension);
    })));
  }
}

/// Douala's own time (UTC+1 all year), whatever the browser's zone.
DateTime inDouala(DateTime value) => value.toUtc().add(const Duration(hours: 1));

const _longest = 120;
/// What nobody sees in a name but a computer obeys: the marks that turn the reading around (« gpj.exe » shown « exe.jpg »).
final _hidden = RegExp('[\u00AD\u061C\u180E\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF\uFFF9-\uFFFB]');
final _separators = RegExp(r'[\\/:|\t\r\n]+'), _refused = RegExp(r'[*?"<>,\u0000-\u001F\u007F-\u009F]');
final _spaces = RegExp(r'\s+'), _edges = RegExp(r'^[.\s]+|[.\s]+$');

/// One part of a file name, without anything Windows refuses; [otherwise] when nothing is left.
String _part(String? value, String otherwise) {
  final whole = String.fromCharCodes((value ?? '').runes.where((r) => r < 0xD800 || r > 0xDFFF));
  final clean = whole.replaceAll(_hidden, '').replaceAll(_separators, ' ').replaceAll(_refused, '').replaceAll(_spaces, ' ').replaceAll(_edges, '');
  return clean.isEmpty ? otherwise : clean;
}

/// « Douala - Paul Etoa - Permis de conduire recto - 2026-12-26 - validé.jpg » (founder, 26 December 2026): where, who,
/// what, the day it was sent in Douala, and its result. At most 120 characters: the longest of the first three parts is
/// shortened, never the date, the result or the extension.
String filedFileName({required String city, required String? person, required String document, required DateTime sentAt,
    required FiledState state, required String extension}) {
  final day = inDouala(sentAt);
  final end = ' - ${day.year}-${'${day.month}'.padLeft(2, '0')}-${'${day.day}'.padLeft(2, '0')} - ${state.inFileName}.$extension';
  final parts = [_part(city, 'Ville inconnue'), _part(person, 'Sans nom'), _part(document, 'Document')];
  while (parts.join(' - ').length + end.length > _longest) {
    var longest = 0;
    for (var i = 1; i < parts.length; i++) {
      if (parts[i].length > parts[longest].length) longest = i;
    }
    // One whole visible character at a time: never half an accent or half an emoji.
    parts[longest] = Characters(parts[longest]).skipLast(1).toString().replaceAll(_edges, '');
  }
  return '${parts.join(' - ')}$end';
}

const _plain = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'æ': 'ae', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i',
  'î': 'i', 'ï': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', 'œ': 'oe', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ÿ': 'y', '’': "'",
};
String _fold(String value) => value.toLowerCase().split('').map((c) => _plain[c] ?? c).join().replaceAll(RegExp('[\u0300-\u036F]'), '');

/// The search of a town: every word written, in any order, without accents or capitals.
bool nameMatches(String? name, String search) {
  final words = _fold(search).split(_spaces).where((word) => word.isNotEmpty), folded = _fold(name ?? '');
  return words.every(folded.contains);
}
