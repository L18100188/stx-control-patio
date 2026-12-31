import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositorio.dart' show mensajeDeError;

/// Revisión de documentos de salida (3.8.0): operaciones sube las fotos de los
/// documentos que se le dan al operador; caseta los compara antes de la salida.
class FuenteRevision {
  const FuenteRevision();
  static SupabaseClient get _db => Supabase.instance.client;

  Future<Map<String, dynamic>?> deTracto(String tracto, {String? caja}) async {
    final r = await _db.rpc('ops_revision_salida', params: {'p_tracto': tracto, 'p_caja': caja});
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  Future<List<Map<String, dynamic>>> pendientes() async =>
      [for (final x in (await _db.rpc('ops_salidas_por_revisar') as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Future<Map<String, dynamic>> revisar(String mov, Map<String, dynamic> p) async =>
      Map<String, dynamic>.from(await _db.rpc('ops_revisar_salida', params: {'p_mov': mov, 'p': p}) as Map);

  Future<String> url(String ruta) => _db.storage.from('operaciones').createSignedUrl(ruta, 600);
}

const estadosRevision = {
  'pendiente': ('Falta revisar documentos', Color(0xFFEF6C00), Icons.fact_check_outlined),
  'ok': ('Documentos revisados', Color(0xFF2E7D32), Icons.verified_outlined),
  'autorizada': ('Autorizada por operaciones', Color(0xFF2E7D32), Icons.verified_user_outlined),
  'detenida': ('Salida detenida', Color(0xFFC62828), Icons.block),
};

/// Puede salir con este estado de revisión.
bool revisionLibre(String? estado) => estado == 'ok' || estado == 'autorizada';

/// Tarjeta en la salida de caseta: estado de la revisión del tracto elegido.
class TarjetaRevisionSalida extends StatefulWidget {
  final String tracto;
  final String? caja;
  final FuenteRevision fuente;
  final ValueChanged<String?>? alCambiar; // estado: null = no se pide revisión
  const TarjetaRevisionSalida({super.key, required this.tracto, this.caja, this.fuente = const FuenteRevision(), this.alCambiar});

  @override
  State<TarjetaRevisionSalida> createState() => _TarjetaRevisionSalidaState();
}

class _TarjetaRevisionSalidaState extends State<TarjetaRevisionSalida> {
  Map<String, dynamic>? _r;
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void didUpdateWidget(TarjetaRevisionSalida old) {
    super.didUpdateWidget(old);
    if (old.tracto != widget.tracto || old.caja != widget.caja) _cargar();
  }

  Future<void> _cargar() async {
    setState(() => _cargando = true);
    Map<String, dynamic>? r;
    try {
      r = await widget.fuente.deTracto(widget.tracto, caja: widget.caja);
    } catch (_) {
      r = null; // sin señal: el servidor igual detiene la salida si falta
    }
    if (!mounted) return;
    setState(() {
      _r = r;
      _cargando = false;
    });
    widget.alCambiar?.call(r?['estado'] as String?);
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) return const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator());
    final r = _r;
    if (r == null) return const SizedBox.shrink();
    final e = estadosRevision[r['estado']] ?? estadosRevision['pendiente']!;
    return Card(
      color: e.$2.withValues(alpha: 0.10),
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        leading: Icon(e.$3, color: e.$2),
        title: Text('${e.$1} · ${r['folio']}', style: TextStyle(color: e.$2, fontWeight: FontWeight.w600)),
        subtitle: Text([
          if (r['nota'] != null && r['estado'] != 'ok') '${r['nota']}',
          if (r['motivo'] != null) 'Motivo: ${r['motivo']}',
          if (r['estado'] == 'pendiente') 'Compara cliente, línea, caja y placas con las fotos antes de confirmar la salida',
          if (r['estado'] == 'detenida') 'Espera a que operaciones corrija o autorice',
        ].join('\n')),
        trailing: r['estado'] == 'pendiente' || r['estado'] == 'detenida'
            ? FilledButton(
                onPressed: () async {
                  await Navigator.push(context,
                      MaterialPageRoute<void>(builder: (_) => RevisionSalidaScreen(rev: r, fuente: widget.fuente)));
                  _cargar();
                },
                child: Text(r['estado'] == 'pendiente' ? 'Revisar' : 'Ver'),
              )
            : IconButton(tooltip: 'Actualizar', onPressed: _cargar, icon: const Icon(Icons.refresh)),
      ),
    );
  }
}

/// Lista de salidas del día que piden revisión.
class SalidasPorRevisarScreen extends StatefulWidget {
  final FuenteRevision fuente;
  const SalidasPorRevisarScreen({super.key, this.fuente = const FuenteRevision()});

  @override
  State<SalidasPorRevisarScreen> createState() => _SalidasPorRevisarScreenState();
}

class _SalidasPorRevisarScreenState extends State<SalidasPorRevisarScreen> {
  late Future<List<Map<String, dynamic>>> _datos = widget.fuente.pendientes();

  void _recargar() => setState(() => _datos = widget.fuente.pendientes());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Revisión de documentos'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _datos,
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text(mensajeDeError(snap.error!)));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final l = snap.data!;
          if (l.isEmpty) {
            return const Center(
                child: Padding(padding: EdgeInsets.all(24), child: Text('No hay salidas asignadas por revisar hoy')));
          }
          return RefreshIndicator(
            onRefresh: () async => _recargar(),
            child: ListView(padding: const EdgeInsets.all(12), children: [
              for (final r in l)
                Card(
                  child: ListTile(
                    leading: Icon(estadosRevision[r['estado']]?.$3, color: estadosRevision[r['estado']]?.$2),
                    title: Text('Tracto ${r['tracto'] ?? '—'} · Caja ${r['caja'] ?? '—'}'),
                    subtitle: Text([
                      '${r['folio']} · ${estadosRevision[r['estado']]?.$1 ?? ''}',
                      if (r['operador'] != null) '${r['operador']}',
                      '${(r['documentos'] as List? ?? const []).length} foto(s)',
                    ].join(' · ')),
                    onTap: () async {
                      await Navigator.push(
                          context, MaterialPageRoute<void>(builder: (_) => RevisionSalidaScreen(rev: r, fuente: widget.fuente)));
                      _recargar();
                    },
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }
}

/// Caseta compara las fotos con lo asignado y palomea.
class RevisionSalidaScreen extends StatefulWidget {
  final Map<String, dynamic> rev;
  final FuenteRevision fuente;
  const RevisionSalidaScreen({super.key, required this.rev, this.fuente = const FuenteRevision()});

  @override
  State<RevisionSalidaScreen> createState() => _RevisionSalidaScreenState();
}

class _RevisionSalidaScreenState extends State<RevisionSalidaScreen> {
  final _ok = <String, bool>{'cliente': false, 'linea': false, 'caja': false, 'placas': false};
  final _nota = TextEditingController();
  bool _enviando = false;

  Map<String, dynamic> get r => widget.rev;
  List get _docs => r['documentos'] as List? ?? const [];

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    final todo = _ok.values.every((v) => v);
    if (!todo || _docs.isEmpty) {
      final faltan = [
        for (final e in _ok.entries)
          if (!e.value) {'cliente': 'cliente', 'linea': 'línea', 'caja': 'caja', 'placas': 'placas'}[e.key]!
      ];
      final seguir = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('¿Detener la salida?'),
          content: Text(_docs.isEmpty
              ? 'Operaciones no ha subido las fotos de los documentos. Se avisa a operaciones y la unidad no puede salir.'
              : 'No coincide: ${faltan.join(', ')}. Se avisa a operaciones y la unidad no puede salir hasta que corrija o autorice.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Regresar')),
            FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC62828)),
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Detener y avisar')),
          ],
        ),
      );
      if (seguir != true) return;
    }
    setState(() => _enviando = true);
    try {
      final res = await widget.fuente.revisar('${r['id']}', {..._ok, if (_nota.text.trim().isNotEmpty) 'nota': _nota.text.trim()});
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(res['estado'] == 'ok'
              ? 'Documentos correctos: ya puedes registrar la salida'
              : 'Salida detenida: se avisó a operaciones')));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensajeDeError(e))));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final e = estadosRevision[r['estado']] ?? estadosRevision['pendiente']!;
    final datos = [
      ('cliente', 'Cliente', r['cliente']),
      ('linea', 'Línea de la caja', r['linea']),
      ('caja', 'Número de caja', r['caja']),
      ('placas', 'Placas del tracto ${r['tracto'] ?? ''}', r['placas']),
    ];
    return Scaffold(
      appBar: AppBar(title: Text('Revisión ${r['folio']}')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          color: e.$2.withValues(alpha: 0.10),
          child: ListTile(
            leading: Icon(e.$3, color: e.$2),
            title: Text(e.$1, style: TextStyle(color: e.$2, fontWeight: FontWeight.w600)),
            subtitle: Text([
              if (r['operador'] != null) 'Operador: ${r['operador']}',
              if (r['destino'] != null) 'Destino: ${r['destino']}',
              if (r['nota'] != null) '${r['nota']}',
            ].join('\n')),
          ),
        ),
        const SizedBox(height: 8),
        Text('Fotos de los documentos', style: tema.textTheme.titleMedium),
        const SizedBox(height: 4),
        if (_docs.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.no_photography_outlined, color: Color(0xFFC62828)),
              title: Text('Operaciones no ha subido las fotos'),
              subtitle: Text('Detén la salida para avisarles'),
            ),
          )
        else
          SizedBox(
            height: 220,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final d in _docs) _Foto(ruta: '${(d as Map)['ruta']}', nombre: '${d['nombre']}', fuente: widget.fuente),
            ]),
          ),
        const SizedBox(height: 12),
        Text('¿Coincide con las fotos y con la unidad?', style: tema.textTheme.titleMedium),
        for (final (k, t, v) in datos)
          CheckboxListTile(
            value: _ok[k],
            onChanged: _docs.isEmpty ? null : (x) => setState(() => _ok[k] = x ?? false),
            title: Text('${v ?? '—'}', style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(t),
          ),
        TextField(
          controller: _nota,
          decoration: const InputDecoration(labelText: 'Nota (opcional)', hintText: 'Ej. la carta porte trae otra caja'),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _enviando ? null : _guardar,
          icon: const Icon(Icons.check),
          label: Text(_docs.isNotEmpty && _ok.values.every((v) => v) ? 'Todo coincide' : 'Detener y avisar a operaciones'),
        ),
      ]),
    );
  }
}

class _Foto extends StatelessWidget {
  final String ruta, nombre;
  final FuenteRevision fuente;
  const _Foto({required this.ruta, required this.nombre, required this.fuente});

  bool get _pdf => ruta.toLowerCase().endsWith('.pdf');

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: fuente.url(ruta),
      builder: (context, snap) {
        final url = snap.data;
        return Padding(
          padding: const EdgeInsets.only(right: 8),
          child: InkWell(
            onTap: url == null
                ? null
                : () => showDialog<void>(
                      context: context,
                      builder: (c) => Dialog.fullscreen(
                        child: Stack(children: [
                          Positioned.fill(
                            child: _pdf
                                ? const Center(child: Text('PDF: ábrelo desde operaciones'))
                                : InteractiveViewer(maxScale: 6, child: Image.network(url, fit: BoxFit.contain)),
                          ),
                          Positioned(
                              top: 8, right: 8, child: IconButton.filled(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close))),
                        ]),
                      ),
                    ),
            child: SizedBox(
              width: 160,
              child: Column(children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: url == null
                        ? const ColoredBox(color: Colors.black12, child: Center(child: CircularProgressIndicator()))
                        : _pdf
                            ? const ColoredBox(color: Colors.black12, child: Center(child: Icon(Icons.picture_as_pdf, size: 48)))
                            : Image.network(url, fit: BoxFit.cover, width: 160,
                                errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined))),
                  ),
                ),
                Text(nombre, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ),
        );
      },
    );
  }
}
