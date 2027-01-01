import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_application_models.dart';
import 'driver_application_page.dart' show applicationMessage;
import 'driver_file_parts.dart' show townSeats;
import 'driver_hub_page.dart';

/// Whether the approved car still has no number of seats: no request then reaches its driver.
bool carSeatsMissing(LoginFlow login) =>
    login.canCompleteVehicle && login.application!.missing.contains('offeredPassengerSeats');

/// Founder, 16 December 2026 (« c'est bien beau de dire ce qui bloque mais faut permettre à la personne de le réparer »):
/// straight to the two numbers that are missing; the profile when something else is in the way.
Future<void> openCarSeats(BuildContext context, LoginFlow login) async {
  if (login.application == null) await login.refreshApplication();
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => carSeatsMissing(login) ? CarSeatsPage(login: login) : DriverHubPage(login: login)));
}

/// The people the car may carry and the seats offered, and nothing else. The other details stay as they are.
class CarSeatsPage extends StatefulWidget {
  const CarSeatsPage({super.key, required this.login});
  final LoginFlow login;
  @override
  State<CarSeatsPage> createState() => _CarSeatsPageState();
}

class _CarSeatsPageState extends State<CarSeatsPage> {
  late final int? _known = widget.login.application?.vehicle.authorizedTotalCapacity;
  late final _total = TextEditingController(text: _known?.toString() ?? '');
  late final _seats = TextEditingController(text: _known == null ? '' : '${_most(_known)}');
  bool _seatsTyped = false, _busy = false;
  String? _totalError, _seatsError, _message;

  static int _most(int total) => math.min(5, total - 1);

  @override
  void dispose() {
    _total.dispose();
    _seats.dispose();
    super.dispose();
  }

  void _totalChanged(String text) {
    final total = int.tryParse(text);
    setState(() {
      _totalError = null;
      _seatsError = null;
      // The usual answer is written for him; he may offer fewer seats.
      if (!_seatsTyped) _seats.text = total == null || total < 2 || total > 99 ? '' : '${_most(total)}';
    });
  }

  Future<void> _save() async {
    final login = widget.login, car = login.application?.vehicle;
    final total = int.tryParse(_total.text), seats = int.tryParse(_seats.text);
    setState(() {
      _message = null;
      _totalError = total == null || total < 2 || total > 99 ? tr('Écris un nombre entre 2 et 99 (souvent 5).') : null;
      _seatsError = seats == null || seats < 1 || seats > 5 ? tr('Écris un nombre entre 1 et 5.')
          : _totalError == null && seats > total! - 1
              ? tr('Au plus {v1} : la capacité de {total} compte déjà le chauffeur.', {'v1': total - 1, 'total': total}) : null;
    });
    if (_totalError != null || _seatsError != null || _busy) return;
    if (car == null) {
      setState(() => _message = tr('Ton dossier n’a pas pu être lu. Réessaie.'));
      return login.refreshApplication();
    }
    setState(() => _busy = true);
    // A lost answer is asked again, the same request: never a second one.
    await (login.pendingApplication != null ? login.resumeApplication() : login.saveVehicle(VehicleData(brand: car.brand, model: car.model, year: car.year, color: car.color,
        registration: car.registration, authorizedTotalCapacity: total, offeredPassengerSeats: seats, usageRight: car.usageRight)));
    if (!mounted) return;
    final saved = login.application?.vehicle.offeredPassengerSeats == seats;
    setState(() {
      _busy = false;
      _message = saved ? null : applicationMessage(login.applicationFailure) ?? tr('Ça n’a pas pu être enregistré. Réessaie.');
    });
    if (!saved) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr('Les places de ta voiture sont enregistrées.'))));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return WakaPage(busy: _busy, title: tr('Places de ma voiture'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Regarde ta carte grise : le nombre de personnes y est écrit, chauffeur compris.'), style: theme.textTheme.bodyLarge),
      const SizedBox(height: 20),
      TextField(key: const Key('car-total'), controller: _total, readOnly: _busy || _known != null, autofocus: _known == null,
          keyboardType: TextInputType.number, inputFormatters: digits, maxLength: 2, onChanged: _totalChanged,
          decoration: InputDecoration(labelText: tr('Places en tout, avec la tienne'), counterText: '',
              helperText: tr('Souvent 5 pour une berline.'), errorText: _totalError, errorMaxLines: 3)),
      const SizedBox(height: 16),
      TextField(key: const Key('car-seats'), controller: _seats, readOnly: _busy, keyboardType: TextInputType.number,
          inputFormatters: digits, maxLength: 1, onChanged: (_) => setState(() { _seatsTyped = true; _seatsError = null; }),
          decoration: InputDecoration(labelText: tr('Places pour les passagers'), counterText: '',
              helperText: tr('Sans la tienne, 5 au maximum.'), errorText: _seatsError, errorMaxLines: 3)),
      if (_seatsError == null) if (townSeats(_seats.text) case final limit?)
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(limit, style: theme.textTheme.bodySmall)),
      const SizedBox(height: 12),
      Text(tr('Vérifie bien : une fois enregistrés, ces nombres ne changent plus.'), style: theme.textTheme.bodySmall),
      const SizedBox(height: 20),
      FilledButton(key: const Key('save-seats'), onPressed: _busy ? null : _save, child: Text(tr('Enregistrer'))),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true,
          child: Text(_message!, style: TextStyle(color: theme.colorScheme.error)))),
    ]));
  }
}
