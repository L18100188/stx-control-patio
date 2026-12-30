import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaCorta;
import 'clientes_screen.dart';
import 'datos_ops.dart';
import 'detalle_ops_screen.dart';
import 'mensajes_ops.dart';

/// Mi tablero de servicio a cliente: cada servicio con su semáforo
/// (atención, por asignar, en ruta, sin POD, por cerrar, listo, facturado),
/// alertas en la app y el estatus del día por cliente.
class ServicioClienteScreen extends StatefulWidget {
  final FuenteOps fuente;
  final Semaforo? filtroInicial;
  const ServicioClienteScreen({super.key, this.fuente = const FuenteOps(), this.filtroInicial});

  @override
  State<ServicioClienteScreen> createState() => _ServicioClienteScreenState();
}

class _ServicioClienteScreenState extends State<ServicioClienteScreen> {
  int _dias = 7; // servicios de los últimos N días (los sin POD y por cerrar se arrastran)
  late Future<List<Fila>> _datos = _cargar();
  late Semaforo? _filtro = widget.filtroInicial;
  String? _cliente;
  String _q = '';
  Timer? _reloj;
  final Set<String> _alertados = {};
  bool _primera = true;
  List<Fila> _catClientes = const [];

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(minutes: 1), (_) => _recargar());
    widget.fuente.clientes().then((c) {
      if (mounted) setState(() => _catClientes = c);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  Future<List<Fila>> _cargar() async {
    final h = DateTime.now();
    final hoy = DateTime(h.year, h.month, h.day);
    final lista = await widget.fuente.tablero(hoy.subtract(Duration(days: _dias - 1)), hoy.add(const Duration(days: 1)));
    _avisarNuevas(lista);
    return lista;
  }

  /// Alerta en la app cuando un servicio entra a "Atención" (rojo, imprevisto, cita en riesgo).
  void _avisarNuevas(List<Fila> lista) {
    final atencion = [for (final m in lista) if (semaforoDe(m) == Semaforo.atencion) m];
    final nuevas = [for (final m in atencion) if (!_alertados.contains('${m['id']}:${motivoAtencion(m)}')) m];
    for (final m in atencion) {
      _alertados.add('${m['id']}:${motivoAtencion(m)}');
    }
    if (_primera) {
      _primera = false;
      return;
    }
    if (nuevas.isEmpty || !mounted) return;
    final m = nuevas.first;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: Semaforo.atencion.color,
      duration: const Duration(seconds: 8),
      content: Text('⚠ ${m['folio']} ${texto(m['cliente'])}: ${motivoAtencion(m)}'
          '${nuevas.length > 1 ? ' (+${nuevas.length - 1})' : ''}'),
      action: SnackBarAction(label: 'Ver', textColor: Colors.white, onPressed: () => _abrir(m)),
    ));
  }

  void _recargar() {
    if (!mounted) return;
    setState(() {
      _datos = _cargar();
    });
  }

  Future<void> _abrir(Fila m) async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => DetalleOpsScreen(id: '${m['id']}', fuente: widget.fuente, opera: false, servicio: true)));
    _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Fila>>(
      future: _datos,
      builder: (context, snap) {
        final todos = [for (final m in snap.data ?? const <Fila>[]) if (semaforoDe(m) != null) m];
        final clientes = {for (final m in todos) if (texto(m['cliente']).isNotEmpty) texto(m['cliente']).toUpperCase()}.toList()..sort();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Mi tablero de servicio'),
            actions: [
              IconButton(
                tooltip: 'Estatus al cliente',
                icon: const Icon(Icons.campaign_outlined),
                onPressed: snap.hasData ? () => _estatus(todos, clientes) : null,
              ),
              PopupMenuButton<int>(
                tooltip: 'Periodo',
                icon: const Icon(Icons.date_range),
                initialValue: _dias,
                onSelected: (d) {
                  _dias = d;
                  _recargar();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 1, child: Text('Hoy')),
                  PopupMenuItem(value: 7, child: Text('Últimos 7 días')),
                  PopupMenuItem(value: 30, child: Text('Últimos 30 días')),
                ],
              ),
              IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
            ],
          ),
          body: !snap.hasData ? EstadoCarga(snap: snap, reintentar: _recargar) : _cuerpo(todos, clientes),
        );
      },
    );
  }

  Widget _cuerpo(List<Fila> todos, List<String> clientes) {
    final q = _q.trim().toUpperCase();
    final delCliente = [for (final m in todos) if (_cliente == null || texto(m['cliente']).toUpperCase() == _cliente) m];
    final cuenta = <Semaforo, int>{};
    for (final m in delCliente) {
      cuenta.update(semaforoDe(m)!, (n) => n + 1, ifAbsent: () => 1);
    }
    final lista = [
      for (final m in delCliente)
        if ((_filtro == null || semaforoDe(m) == _filtro) &&
            (q.isEmpty || '${m['folio']} ${m['caja'] ?? ''} ${m['guia'] ?? ''} ${m['cliente'] ?? ''} ${rutaTexto(m)}'.toUpperCase().contains(q)))
          m
    ]..sort((a, b) => semaforoDe(a)!.index.compareTo(semaforoDe(b)!.index));
    final atencion = [for (final m in delCliente) if (semaforoDe(m) == Semaforo.atencion) m];
    return RefreshIndicator(
      onRefresh: () async {
        _recargar();
        await _datos;
      },
      child: Angosto(
        child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
          if (atencion.isNotEmpty)
            Card(
              color: const Color(0xFFFFEBEE),
              child: Column(children: [
                for (final m in atencion.take(5))
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.warning_amber_rounded, color: Semaforo.atencion.color),
                    title: Text('${m['folio']} · ${texto(m['cliente'])} · ${texto(m['caja'])}'),
                    subtitle: Text(motivoAtencion(m)),
                    onTap: () => _abrir(m),
                  ),
                if (atencion.length > 5)
                  TextButton(onPressed: () => setState(() => _filtro = Semaforo.atencion), child: Text('Ver las ${atencion.length}')),
              ]),
            ),
          Wrap(spacing: 6, runSpacing: 6, children: [
            ChoiceChip(
              label: Text('Todos (${delCliente.length})'),
              selected: _filtro == null,
              onSelected: (_) => setState(() => _filtro = null),
            ),
            for (final s in Semaforo.values)
              if ((cuenta[s] ?? 0) > 0 || _filtro == s)
                ChoiceChip(
                  avatar: CircleAvatar(backgroundColor: s.color, radius: 6),
                  label: Text('${s.titulo} (${cuenta[s] ?? 0})'),
                  selected: _filtro == s,
                  onSelected: (v) => setState(() => _filtro = v ? s : null),
                ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Folio, caja, referencia o ruta', isDense: true),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: DropdownButton<String?>(
                isExpanded: true,
                value: clientes.contains(_cliente) ? _cliente : null,
                hint: const Text('Todos los clientes'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Todos los clientes')),
                  for (final c in clientes) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _cliente = v),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          if (lista.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin servicios'))),
          for (final m in lista) _Renglon(m: m, alTocar: () => _abrir(m)),
        ]),
      ),
    );
  }

  Future<void> _estatus(List<Fila> todos, List<String> clientes) async {
    if (clientes.isEmpty) {
      avisar(context, 'Sin servicios con cliente en el periodo');
      return;
    }
    final elegido = _cliente ??
        await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          builder: (ctx) => ListView(shrinkWrap: true, children: [
            const ListTile(title: Text('¿A qué cliente le mandas el estatus?')),
            for (final c in clientes)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(c),
                subtitle: Text('${todos.where((m) => texto(m['cliente']).toUpperCase() == c && _abierto(m)).length} servicios abiertos'),
                onTap: () => Navigator.pop(ctx, c),
              ),
          ]),
        );
    if (elegido == null || !mounted) return;
    final movs = [for (final m in todos) if (texto(m['cliente']).toUpperCase() == elegido && _abierto(m)) m];
    if (movs.isEmpty) {
      avisar(context, 'Sin servicios abiertos de $elegido');
      return;
    }
    final cat = _catClientes.where((c) => '${c['nombre']}'.toUpperCase() == elegido).firstOrNull;
    await mostrarEstatusCliente(context, elegido, movs, cat);
  }

  /// Abiertos o entregados hoy (lo que le interesa al cliente en el estatus).
  bool _abierto(Fila m) {
    if (m['estado_op'] == 'cancelado') return false;
    if (m['estado_op'] != 'entregado') return true;
    final l = DateTime.tryParse(texto(m['hora_llegada']))?.toLocal();
    final h = DateTime.now();
    return l != null && l.year == h.year && l.month == h.month && l.day == h.day;
  }
}

class _Renglon extends StatelessWidget {
  final Fila m;
  final VoidCallback alTocar;
  const _Renglon({required this.m, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    final s = semaforoDe(m)!;
    final tema = Theme.of(context);
    return Card(
      child: InkWell(
        onTap: alTocar,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(border: Border(left: BorderSide(color: s.color, width: 5))),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${m['folio']} · ${texto(m['cliente']).isEmpty ? 'Sin cliente' : m['cliente']}',
                    style: tema.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
              ),
              Etiqueta(s.titulo, s.color),
            ]),
            const SizedBox(height: 4),
            Text([
              tiposMovimiento[m['tipo']] ?? '',
              if (texto(m['caja']).isNotEmpty) 'Caja ${m['caja']}',
              if (texto(m['guia']).isNotEmpty) 'Ref ${m['guia']}',
              fechaCorta(texto(m['fecha'])),
              if (m['hora_cita'] != null) 'Cita ${texto(m['hora_cita']).substring(0, 5)}',
            ].join(' · ')),
            if (rutaTexto(m).isNotEmpty) Text(rutaTexto(m), style: tema.textTheme.bodySmall),
            if (s == Semaforo.atencion) Text(motivoAtencion(m), style: TextStyle(color: s.color, fontWeight: FontWeight.w600)),
            Row(children: [
              Expanded(
                child: Text(
                  [
                    estadosOp[m['estado_op']] ?? '',
                    if (texto(m['unidad']).isNotEmpty) 'Tracto ${m['unidad']}',
                    if (texto(m['operador']).isNotEmpty) texto(m['operador']),
                  ].join(' · '),
                  style: tema.textTheme.bodySmall,
                ),
              ),
              if (m['precio'] != null) Text(dinero(m['precio'], '${m['moneda'] ?? 'USD'}'), style: tema.textTheme.bodySmall),
              if ((m['documentos'] as num? ?? 0) > 0) ...[
                const SizedBox(width: 6),
                Icon(Icons.attach_file, size: 14, color: tema.colorScheme.outline),
                Text('${m['documentos']}', style: tema.textTheme.bodySmall),
              ],
            ]),
          ]),
        ),
      ),
    );
  }
}

/// Estatus del cliente con un toque: WhatsApp a cada contacto que recibe estatus, correo o copiar.
Future<void> mostrarEstatusCliente(BuildContext context, String cliente, List<Fila> movs, Fila? cat) {
  final texto0 = armarMensaje(TipoMensaje.estatus, movs).replaceFirst('*STX · Estatus', '*STX · Estatus $cliente ·');
  final contactos = [
    for (final k in (cat?['contactos'] as List? ?? const []))
      if ((k as Map)['recibe_estatus'] == true) Map<String, dynamic>.from(k)
  ];
  final whats = <(String, String)>[
    if (texto(cat?['whatsapp']).isNotEmpty) ('Principal', texto(cat?['whatsapp'])),
    for (final k in contactos)
      if (texto(k['whatsapp']).isNotEmpty) (texto(k['nombre']), texto(k['whatsapp'])),
  ];
  final correos = {
    ...texto(cat?['correos']).split(RegExp(r'[,;\s]+')).where((c) => c.contains('@')),
    for (final k in contactos)
      if (texto(k['correo']).contains('@')) texto(k['correo']),
  }.toList();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Estatus · $cliente', style: Theme.of(ctx).textTheme.titleMedium),
        if (cat == null)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('El cliente no está en el catálogo: agrégalo con sus contactos para mandarlo con un toque.'),
          ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.4),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SingleChildScrollView(child: SelectableText(texto0)),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (n, w) in whats)
            FilledButton.tonalIcon(
              onPressed: () => abrirWhatsApp(w, texto0),
              icon: const Icon(Icons.chat_outlined),
              label: Text('WhatsApp $n'),
            ),
          OutlinedButton.icon(
            onPressed: () => launchUrl(Uri(
              scheme: 'mailto',
              path: correos.join(','),
              queryParameters: {'subject': 'STX · Estatus $cliente', 'body': texto0.replaceAll('*', '')},
            )),
            icon: const Icon(Icons.mail_outline),
            label: Text(correos.isEmpty ? 'Correo' : 'Correo (${correos.length})'),
          ),
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: texto0));
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Estatus copiado')));
              }
            },
            icon: const Icon(Icons.copy),
            label: const Text('Copiar'),
          ),
        ]),
      ]),
    ),
  );
}
