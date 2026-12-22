// The way from a ride that is too long to the Voyages tab. Part of voyages_page.dart: it shares that file's helpers.
part of 'voyages_page.dart';

/// Under « Trop loin pour une course en ville »: the trip between the two towns when they are known, with the next
/// departure really published, then the button to Voyages. Without two towns, the button alone.
class VoyageLink extends StatefulWidget {
  const VoyageLink({super.key, required this.login, required this.route, required this.onOpen});
  final LoginFlow login;
  final VoyageRoute route;
  final ValueChanged<VoyageRoute> onOpen;
  @override
  State<VoyageLink> createState() => _VoyageLinkState();
}

class _VoyageLinkState extends State<VoyageLink> {
  /// Null while the list is being read.
  ({RouteDepartures state, DateTime? at, int? priceXaf})? _next;

  @override
  void initState() {
    super.initState();
    if (widget.route.complete) _read();
  }

  @override
  void didUpdateWidget(VoyageLink old) {
    super.didUpdateWidget(old);
    if (old.route.from == widget.route.from && old.route.to == widget.route.to) return;
    _next = null;
    if (widget.route.complete) _read();
  }

  Future<void> _read() async {
    final route = widget.route, session = widget.login.session, client = widget.login.clientInstance;
    var next = (state: RouteDepartures.unknown, at: null as DateTime?, priceXaf: null as int?);
    if (session != null && client != null) {
      try {
        final gateway = widget.login.gateway;
        if (gateway is VoyageSearchGateway) {
          final page = await (gateway as VoyageSearchGateway).searchVoyages(session, client, from: route.from, to: route.to);
          next = departuresOf([for (final f in page.voyages) (f.voyage, f.fromIndex, f.toIndex)], complete: page.next == null);
        } else {
          next = nextDeparture(await (gateway as VoyageGateway).upcomingVoyages(session, client), route);
        }
      } on PhotoProblem {
        // Not read: nothing is claimed, the button still opens Voyages.
      }
    }
    if (mounted && route.from == widget.route.from && route.to == widget.route.to) setState(() => _next = next);
  }

  String get _detail {
    final next = _next;
    final asking = widget.login.gateway is VoyageRequestGateway;
    return switch (next?.state) {
      null => tr('Recherche des départs…'),
      RouteDepartures.available => tr('Prochain départ : {day}, {time} · {price} F la place',
          {'day': _dayLabel(next!.at!.toLocal()), 'time': _hour(next.at!), 'price': next.priceXaf}),
      RouteDepartures.full => asking ? tr('Les départs publiés sont complets. Tu peux publier ta demande.')
          : tr('Les départs publiés sont complets.'),
      RouteDepartures.none => asking ? tr('Aucun départ publié pour l’instant. Tu peux publier ta demande.')
          : tr('Aucun départ publié pour l’instant.'),
      RouteDepartures.unknown => tr('Les départs sont dans Voyages.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, route = widget.route;
    final button = FilledButton.icon(onPressed: () => widget.onOpen(route), icon: const Icon(Icons.route_outlined),
        label: Text(tr('Voir les voyages')));
    if (!route.complete) return button;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (route.near) Text(tr('Entre les villes les plus proches'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        Semantics(label: tr('Voyage de {from} à {to}', {'from': route.from, 'to': route.to}), excludeSemantics: true,
            child: Text('${route.from} → ${route.to}', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        const SizedBox(height: 2),
        Semantics(liveRegion: true, child: Text(_detail, style: muted)),
        const SizedBox(height: 12),
        button,
      ]),
    );
  }
}
