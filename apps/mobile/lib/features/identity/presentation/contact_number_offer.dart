import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../../home/application/new_version.dart';
import '../application/login_flow.dart';
import '../data/contact_number_models.dart';
import '../data/login_client.dart';
import '../data/vehicle_photo_models.dart';
import 'contact_number_page.dart';
import 'invitation_code.dart' show openSession;

/// When the number the team can call somebody back on is asked for (founder, 26 December 2026, by form: everyone, when the
/// account is created; required for the new ones; an account that exists already is invited, never stopped).

/// How often an account without a number is invited to give one.
const contactNumberEvery = Duration(days: 7);
/// How long the first screens may wait for the server before the app opens without it.
const _patience = Duration(seconds: 5);

/// The new account whose number is still to be asked for, on this device.
const contactNumberWaitsKey = 'ouimoon.contactNumberWaits';
Future<void> contactNumberWaits(String account) => writePreference(contactNumberWaitsKey, account);
Future<String?> contactNumberWaiting() => readPreference(contactNumberWaitsKey);
void _waitsNoMore() => unawaited(writePreference(contactNumberWaitsKey, '').catchError((Object _) {}));

/// When this account was last asked, or its number last read: each account of a shared phone has its own week.
String contactNumberAskedKey(String account) => 'ouimoon.contactNumberAsked.$account';
Future<void> _asked(String account) => writePreference(contactNumberAskedKey(account), '${DateTime.now().millisecondsSinceEpoch}');
Future<bool> _askedLately(String account) async {
  final at = int.tryParse(await readPreference(contactNumberAskedKey(account)) ?? '');
  if (at == null) return false;
  final since = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at));
  // A date to come (the phone's clock was wrong) counts for nothing.
  return !since.isNegative && since < contactNumberEvery;
}

Future<ContactNumber> _read(LoginFlow login) {
  final (session, client) = openSession(login);
  return (login.gateway as ContactNumberGateway).contactNumber(session, client).timeout(_patience);
}

/// A ride or a voyage is under way or about to be, as client or driver; true too when the server cannot say.
Future<bool> _underWay(LoginFlow login) async {
  if (!newVersion.quiet) return true;
  final gateway = login.gateway, now = DateTime.now();
  bool around(DateTime from, DateTime to) =>
      now.isAfter(from.subtract(const Duration(hours: 1))) && now.isBefore(to.add(const Duration(hours: 2)));
  try {
    final (session, client) = openSession(login);
    final found = await Future.wait<bool>([
      if (gateway is RideGateway) ...[
        (gateway as RideGateway).activeRide(session, client).then((ride) => ride != null),
        (gateway as RideGateway).currentSearch(session, client).then((search) => search != null),
      ],
      if (gateway is DriverRideGateway)
        (gateway as DriverRideGateway).driverProposals(session, client).then((proposals) => proposals.isNotEmpty),
      if (gateway is VoyageGateway) ...[
        (gateway as VoyageGateway).myVoyageReservations(session, client).then((seats) => seats.any((s) => s.state == 'awaiting_payment' ||
            s.state == 'boarded' && s.arrival?.state != 'paid' || s.state == 'confirmed' && around(s.boardingAt, s.boardingAt))),
        (gateway as VoyageGateway).myVoyages(session, client).then((voyages) => voyages.any((v) => v.state == 'published' &&
            around(v.stops.first.plannedAt, v.stops.last.plannedAt))),
      ],
    ]).timeout(_patience);
    return found.contains(true);
  } on Exception {
    return true;
  }
}

/// Once the main screens are shown, and without holding them back: an account without a number is invited to give it, at
/// most once every [contactNumberEvery], never over a ride, a voyage or another question. [free]: nothing on the current
/// screen would be covered (tests and the shell say it).
Future<void> offerContactNumber(BuildContext context, LoginFlow login, {required bool Function() free}) async {
  final account = login.session?.accountId;
  if (login.gateway is! ContactNumberGateway || account == null) return;
  try {
    if (await _askedLately(account)) return;
    final kept = await _read(login);
    if (kept.number != null) return await _asked(account);
    if (await _underWay(login)) return;
    if (!context.mounted || login.session?.accountId != account || contactNumberOpen || !free()) return;
    // Remembered before the screen shows: closing it in any way counts as « Plus tard ». A new account is asked each time.
    if (!kept.required) await _asked(account);
    if (!context.mounted) return;
    final saved = await askContactNumber(context, login, later: !kept.required, back: false, autofocus: false);
    if (saved == null) return;
    await _asked(account);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Merci, ton numéro est enregistré.'))));
    }
  } on Exception {
    // No answer, or an older server: asked another time.
  }
}

/// A new account, between its name and « Comment as-tu connu Ouimoon ? »: the number is required, but without an answer from
/// the server the app opens, and asks again at the next opening. [resumed]: the app was closed since the name was given.
class ContactNumberStep extends StatefulWidget {
  const ContactNumberStep({super.key, required this.login, required this.waiting, required this.onDone, this.resumed = false});
  final LoginFlow login;
  /// Shown while the server says whether the number is missing.
  final Widget waiting;
  final VoidCallback onDone;
  final bool resumed;
  @override
  State<ContactNumberStep> createState() => _ContactNumberStepState();
}

class _ContactNumberStepState extends State<ContactNumberStep> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final kept = await _read(widget.login);
      if (!mounted) return;
      if (kept.number != null || !kept.required) return _over(kept);
      // Opened again during a first ride: the ride first.
      if (widget.resumed && await _underWay(widget.login)) {
        if (mounted) widget.onDone();
        return;
      }
      if (mounted) setState(() => _ready = true);
    } on PhotoProblem catch (problem) {
      if (!mounted) return;
      // An older server does not know the question.
      if (problem.failure == PhotoFailure.notFound) return _over();
      widget.onDone();
    } on Exception {
      if (mounted) widget.onDone();
    }
  }

  void _over([ContactNumber? kept]) {
    _waitsNoMore();
    final account = widget.login.session?.accountId;
    if (kept?.number != null && account != null) unawaited(_asked(account).catchError((Object _) {}));
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) => !_ready ? widget.waiting
      : ContactNumberPage(login: widget.login, onDone: (saved) => saved == null ? widget.onDone() : _over(saved));
}
