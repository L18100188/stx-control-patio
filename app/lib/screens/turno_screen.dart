import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../data/repositorio.dart';
import '../models/perfil.dart';
import '../util.dart';
import '../widgets/firma.dart';

/// Entrega de turno entre guardias: resumen, novedades y firma de los dos.
/// El despachador y el admin ven el historial.
class TurnoScreen extends StatelessWidget {
  final Perfil perfil;
  const TurnoScreen({super.key, required this.perfil});

  @override
  Widget build(BuildContext context) {
    if (!perfil.puedeOperar) {
      return Scaffold(appBar: AppBar(title: const Text('Entregas de turno')), body: const _Historial());
    }
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Entrega de turno'),
          bottom: const TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.white,
            tabs: [
              Tab(icon: Icon(Icons.handshake_outlined), text: 'Entregar'),
              Tab(icon: Icon(Icons.history), text: 'Historial'),
            ],
          ),
        ),
        body: TabBarView(children: [_Entregar(perfil: perfil), const _Historial()]),
      ),
    );
  }
}

class _Entregar extends StatefulWidget {
  final Perfil perfil;
  const _Entregar({required this.perfil});

  @override
  State<_Entregar> createState() => _EntregarState();
}

class _EntregarState extends State<_Entregar> {
  final _db = Supabase.instance.client;
  final _id = const Uuid().v4(); // reintentar no duplica
  late Future<Map<String, dynamic>> _resumen = _cargarResumen();
  late final Future<List<Map<String, dynamic>>> _guardias = _cargarGuardias();
  final _notas = TextEditingController();
  final _firmaEntrega = FirmaCtrl();
  final _firmaRecibe = FirmaCtrl();
  String? _recibe;
  String? _recibeNombre;
  bool _mostrarErrores = false;
  bool _enviando = false;

  Future<Map<String, dynamic>> _cargarResumen() async =>
      Map<String, dynamic>.from(await _db.rpc('resumen_turno') as Map);

  Future<List<Map<String, dynamic>>> _cargarGuardias() async =>
      (await _db.rpc('guardias_para_turno') as List).cast<Map<String, dynamic>>();

  @override
  void dispose() {
    _notas.dispose();
    _firmaEntrega.dispose();
    _firmaRecibe.dispose();
    super.dispose();
  }

  Future<void> _enviar() async {
    FocusScope.of(context).unfocus();
    final faltan = [
      if (_recibe == null) 'Quién recibe el turno',
      if (_firmaEntrega.vacia) 'Firma de quien entrega',
      if (_firmaRecibe.vacia) 'Firma de quien recibe',
    ];
    if (faltan.isNotEmpty) {
      setState(() => _mostrarErrores = true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falta: ${faltan.join(', ')}')));
      return;
    }
    setState(() => _enviando = true);
    try {
      final st = _db.storage.from('evidencias');
      const opciones = FileOptions(contentType: 'image/png', upsert: true);
      final rutaEntrega = 'turnos/$_id/entrega.png';
      final rutaRecibe = 'turnos/$_id/recibe.png';
      await st.uploadBinary(rutaEntrega, await _firmaEntrega.aPng(), fileOptions: opciones);
      await st.uploadBinary(rutaRecibe, await _firmaRecibe.aPng(), fileOptions: opciones);
      await _db.rpc('registrar_entrega_turno', params: {
        'p': {
          'id': _id,
          'recibe_por': _recibe,
          'notas': _notas.text.trim(),
          'firma_entrega': rutaEntrega,
          'firma_recibe': rutaRecibe,
        },
      });
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle, color: Colors.green, size: 56),
          title: const Text('Turno entregado'),
          content: Text('$_recibeNombre recibe el turno. El resumen se envió por correo.\n\n'
              'Recuerda: cada quien entra con su propio usuario. Cierra tu sesión en este teléfono.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
        ),
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    Widget seccion(String t) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 8),
          child: Text(t, style: tema.textTheme.titleMedium?.copyWith(color: tema.colorScheme.primary)),
        );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            seccion('Resumen del turno'),
            FutureBuilder<Map<String, dynamic>>(
              future: _resumen,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                if (snap.hasError) {
                  return ListTile(
                    title: Text(mensajeDeError(snap.error!)),
                    trailing: IconButton(
                      icon: const Icon(Icons.refresh),
                      onPressed: () => setState(() {
                        _resumen = _cargarResumen();
                      }),
                    ),
                  );
                }
                return ResumenTurno(r: snap.data!);
              },
            ),
            seccion('Novedades del turno'),
            TextField(
              controller: _notas,
              maxLines: 4,
              decoration: const InputDecoration(
                hintText: 'Ej. Radio con batería baja · Pluma 2 falla · Caja 1001 espera documentos',
              ),
            ),
            seccion('Quién recibe'),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _guardias,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                final lista = snap.data ?? const [];
                if (lista.isEmpty) {
                  return const Text('No hay otros guardias activos. El admin debe darlos de alta en Usuarios.');
                }
                return DropdownButtonFormField<String>(
                  initialValue: _recibe,
                  decoration: InputDecoration(
                    labelText: 'Guardia que recibe *',
                    errorText: _mostrarErrores && _recibe == null ? 'Elige quién recibe' : null,
                  ),
                  items: [
                    for (final g in lista)
                      DropdownMenuItem(value: g['id'] as String, child: Text(g['nombre'] as String)),
                  ],
                  onChanged: (v) => setState(() {
                    _recibe = v;
                    _recibeNombre = lista.firstWhere((g) => g['id'] == v)['nombre'] as String;
                  }),
                );
              },
            ),
            seccion('Firmas'),
            CampoFirma(
              ctrl: _firmaEntrega,
              titulo: 'Entrega: ${widget.perfil.nombre}',
              mostrarError: _mostrarErrores,
            ),
            const SizedBox(height: 12),
            CampoFirma(
              ctrl: _firmaRecibe,
              titulo: 'Recibe: ${_recibeNombre ?? '(elige arriba)'}',
              mostrarError: _mostrarErrores,
            ),
            const SizedBox(height: 8),
            Text(
              'Al firmar, quien recibe confirma que revisó el resumen y las novedades.',
              style: tema.textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _enviando ? null : _enviar,
              icon: _enviando
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.handshake),
              label: const Text('Entregar turno'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tarjetas con lo que hay en patio, lo pendiente y lo que pasó en el turno.
class ResumenTurno extends StatelessWidget {
  final Map<String, dynamic> r;
  const ResumenTurno({super.key, required this.r});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final pendientes = List<String>.from(r['pendientes'] as List? ?? const []);
    final incidencias = List<String>.from(r['incidencias'] as List? ?? const []);
    Widget dato(String t, Object? v, Color c) => Container(
          width: 104,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.withValues(alpha: 0.5)),
          ),
          child: Column(children: [
            Text('${v ?? 0}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: c)),
            Text(t, textAlign: TextAlign.center, style: tema.textTheme.bodySmall),
          ]),
        );
    Widget lista(String titulo, List<String> xs, IconData icono) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$titulo (${xs.length})', style: tema.textTheme.titleSmall),
            if (xs.isEmpty) Text('Ninguna', style: TextStyle(color: Colors.green.shade700)),
            for (final x in xs)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(icono, size: 18, color: Colors.orange.shade800),
                  const SizedBox(width: 6),
                  Expanded(child: Text(x)),
                ]),
              ),
          ]),
        );
    final desde = r['desde'] == null ? null : DateTime.parse(r['desde'] as String);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (desde != null) Text('Desde ${fechaHora(desde)}', style: tema.textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          dato('Entradas del turno', r['entradas'], Colors.green.shade700),
          dato('Salidas del turno', r['salidas'], Colors.orange.shade800),
          dato('Cajas cargadas', r['cajas_cargadas'], Colors.blue),
          dato('Cajas vacías', r['cajas_vacias'], Colors.blueGrey),
          dato('Tractos', r['tractos'], Colors.teal),
          dato('En taller', r['en_taller'], Colors.purple),
          dato('Retenidas', r['retenidas'], Colors.red),
          dato('Personas dentro', r['personas_dentro'], Colors.indigo),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Icon(r['conteo_hoy'] == true ? Icons.check_circle : Icons.schedule,
              color: r['conteo_hoy'] == true ? Colors.green : Colors.orange, size: 18),
          const SizedBox(width: 6),
          Text(r['conteo_hoy'] == true ? 'Conteo de hoy: hecho' : 'Conteo de hoy: pendiente'),
        ]),
        lista('Esperando autorización', pendientes, Icons.hourglass_top),
        lista('Incidencias sin atender', incidencias, Icons.campaign_outlined),
      ],
    );
  }
}

class _Historial extends StatefulWidget {
  const _Historial();

  @override
  State<_Historial> createState() => _HistorialState();
}

class _HistorialState extends State<_Historial> {
  late Future<List<Map<String, dynamic>>> _datos = _cargar();

  Future<List<Map<String, dynamic>>> _cargar() async => await Supabase.instance.client
      .from('v_entregas_turno')
      .select()
      .order('creado_en', ascending: false)
      .limit(60);

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () async => setState(() {
        _datos = _cargar();
      }),
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _datos,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(mensajeDeError(snap.error!)))]);
          final lista = snap.data!;
          if (lista.isEmpty) {
            return ListView(children: const [SizedBox(height: 120), Center(child: Text('Aún no hay entregas de turno'))]);
          }
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              for (final t in lista)
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.handshake_outlined),
                    title: Text('${t['entrega']} → ${t['recibe']}'),
                    subtitle: Text(fechaHora(DateTime.parse(t['creado_en'] as String))),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ResumenTurno(r: Map<String, dynamic>.from(t['resumen'] as Map)),
                      const SizedBox(height: 12),
                      Text('Novedades', style: Theme.of(context).textTheme.titleSmall),
                      Text((t['notas'] as String?) ?? 'Sin novedades'),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
