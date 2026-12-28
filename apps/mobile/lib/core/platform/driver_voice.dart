/// SpeechSynthesis has no gender field. The installed French/English female voices are recognised by their public names
/// and come first; a voice known to be a man's is never used. Chrome on Android names its voices by language and country
/// alone (« français France »): the phone's own voice then speaks, after any recognised one, rather than leaving the
/// driver without his gains, his arrivals and the road alerts.
int driverVoicePriority(String name, String language, {required bool english}) {
  final lang = language.toLowerCase().replaceAll('_', '-');
  if (lang.split('-').first != (english ? 'en' : 'fr')) return -1;
  final lower = name.toLowerCase();
  if (RegExp(r'\b(male|homme|masculin|paul|henri|remy|rémy|thomas|daniel|george|nicolas|claude|liam|james|david|guy|jack|william|alain)\b').hasMatch(lower)) return -1;
  final woman = RegExp(r'\b(female|femme|féminine|serena|hortense|denise|louise|sylvie|josephine|joséphine|eloise|éloïse|audrey|aurélie|aurelie|amélie|amelie|virginie|marie|julie|céline|celine|léa|lea|charlotte|alice|amelia|samantha|aria|jenny|sonia|zoe|ava|emma|allison|susan|victoria|karen|moira|tessa|hazel|zira|fiona|libby|natasha|sara|michelle|sophie|coralie|vivienne|gabrielle|agnès|agnes|isabelle|jacqueline|noémie|noemie|clara|christine|audricette|sylvia|camille)\b');
  final known = woman.hasMatch(lower);
  final bundled = lower == 'google français' || lower == 'google uk english female' ||
      lower == 'google us english' || RegExp(r'^fr-fr-(?:x-fr[cda]|language).*female').hasMatch(lower);
  var score = known ? 20 : bundled ? 2 : 1;
  if (lower.contains('natural') || lower.contains('neural') ||
      lower.contains('premium') || lower.contains('enhanced')) {
    score += 4;
  }
  if (lang == (english ? 'en-cm' : 'fr-cm')) score += 3;
  if (lang == (english ? 'en-gb' : 'fr-fr')) score += 1;
  return score;
}

String? qwenStreet(String text) {
  const names = {
    'boulevard du 20 mai': 'st1', 'boulevard du vingt mai': 'st1',
    'place du 20 mai': 'st2', 'place ahmadou ahidjo': 'st3',
    'avenue ahmadou ahidjo': 'st4', 'rue maréchal foch': 'st5',
    'carrefour warda': 'st6', 'avenue konrad adenauer': 'st7',
    'place de djoungolo': 'st8', 'rue onambélé nkou': 'st9',
    'rue 1.070': 'st10', 'rue 1070': 'st10', 'rond-point de nlongkak': 'st11',
    'rue joseph mballa eloumdem': 'st12',
  };
  if (!text.startsWith('Tu roules sur ')) return null;
  final street = text.substring(14).toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  return names[street];
}
