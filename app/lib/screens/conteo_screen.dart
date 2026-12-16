import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositorio.dart';
import '../data/tiempo_real.dart';
import '../models/perfil.dart';
import '../util.dart';
import 'incidencias_screen.dart';

/// Conteo físico del patio: el guardia recorre el patio y marca lo que ve.
/// Al terminar, el sistema compara con el inventario y avisa diferencias por correo.
class ConteoScreen extends StatefulWidget {
  final Perfil perfil;
  const ConteoScreen({super.key, required this.perfil});

  @override
  State<ConteoScreen> createState() => _ConteoScreenState();
}

class _ConteoScreenState extends State<ConteoScreen> {
  SupabaseClient get _db => Supabase.instance.client;
  bool _cargando = true;
  String? _error;
  Map<String, dynamic>? _abierto; // conteo en curso
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _historial = [];
  final _busqueda = TextEditingController();
  String _filtro = 'pendientes';
  String _seccion = 'unidades'; // unidades | rondin
  List<Map<String, dynamic>> _areas = [];
  Map<int, Map<String, dynamic>> _rondin = {}; // área → revisión guardada
  EscuchaCambios? _escucha;

  bool get _puedeContar => widget.perfil.puedeOperar;

  @override
  void initState() {
    super.initState();
    _cargar();
    try {
      // Si dos guardias cuentan a la vez, ven lo que marca el otro
      _escucha = EscuchaCambios('conteo', ['conteo_items', 'conteo_rondin'], () {
        if (mounted) _cargar(silencioso: true);
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _escucha?.cerrar();
    _busqueda.dispose();
    super.dispose();
  }

  Future<void> _cargar({bool silencioso = false}) async {
    if (!silencioso) setState(() => _cargando = true);
    try {
      final conteos = await _db.from('v_conteos').select().order('iniciado_en', ascending: false).limit(20);
      final abierto = conteos.where((c) => c['cerrado_en'] == null).firstOrNull;
      final items = abierto == null
          ? <Map<String, dynamic>>[]
          : await _db.from('conteo_items').select().eq('conteo_id', abierto['id'] as String).order('numero');
      final areas = abierto == null
          ? <Map<String, dynamic>>[]
          : await _db.from('rondin_areas').select().eq('activa', true).order('orden');
      final rondin = abierto == null
          ? <Map<String, dynamic>>[]
          : await _db.from('conteo_rondin').select().eq('conteo_id', abierto['id'] as String);
      if (!mounted) return;
      setState(() {
        _abierto = abierto;
        _items = items;
        _areas = areas;
        _rondin = {for (final r in rondin) (r['area_id'] as num).toInt(): r};
        _historial = conteos.where((c) => c['cerrado_en'] != null).toList();
        _cargando = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = mensajeDeError(e);
          _cargando = false;
        });
      }
    }
  }

  void _aviso(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _iniciar() async {
    try {
      await _db.rpc('iniciar_conteo');
      await _cargar();
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  Future<void> _marcar(Map<String, dynamic> item, bool encontrada) async {
    // Se marca de inmediato en pantalla y luego se guarda
    setState(() => item['encontrada'] = encontrada);
    try {
      await _db.rpc('marcar_conteo_item', params: {'p_item': item['id'], 'p_encontrada': encontrada});
    } catch (e) {
      _aviso(mensajeDeError(e));
      _cargar(silencioso: true);
    }
  }

  Future<void> _agregarSinRegistro() async {
    final c = TextEditingController();
    final linea = TextEditingController();
    var tipo = 'caja';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Unidad que no está en la lista'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Úsalo si encuentras en el patio una caja o tracto que el sistema no tiene registrado.'),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'caja', label: Text('Caja')),
                ButtonSegment(value: 'tractocamion', label: Text('Tracto')),
              ],
              selected: {tipo},
              onSelectionChanged: (x) => set(() => tipo = x.first),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Número'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: linea,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Línea (si se ve)'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Agregar')),
          ],
        ),
      ),
    );
    final numero = c.text.trim().toUpperCase();
    final textoLinea = linea.text.trim();
    Future.delayed(const Duration(seconds: 1), () {
      c.dispose();
      linea.dispose();
    });
    if (ok != true || numero.isEmpty) return;
    try {
      await _db.rpc('agregar_conteo_extra', params: {
        'p_conteo': _abierto!['id'],
        'p_numero': numero,
        'p_tipo': tipo,
        'p_linea': textoLinea,
      });
      await _cargar(silencioso: true);
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  /// Guarda la revisión de un área del rondín.
  Future<bool> _guardarArea(int area, List<bool> marcas, String comentario) async {
    try {
      await _db.rpc('marcar_rondin', params: {
        'p_conteo': _abierto!['id'],
        'p_area': area,
        'p_buen_estado': marcas[0],
        'p_iluminacion': marcas[1],
        'p_camara': marcas[2],
        'p_limpia': marcas[3],
        'p_comentario': comentario,
      });
      await _cargar(silencioso: true);
      return true;
    } catch (e) {
      _aviso(mensajeDeError(e));
      return false;
    }
  }

  int get _areasFaltan => _areas.where((a) => !_rondin.containsKey((a['id'] as num).toInt())).length;
  int get _areasConFalla => _rondin.values.where((r) => !_areaBien(r)).length;

  Future<void> _terminar() async {
    final noEncontradas = _items.where((i) => i['en_sistema'] == true && i['encontrada'] == false).length;
    final sinRegistro = _items.where((i) => i['en_sistema'] != true).length;
    final fallas = _areasConFalla;
    final notas = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Terminar el conteo?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(noEncontradas + sinRegistro == 0
              ? 'Unidades: todo coincide con el sistema ✓'
              : 'Unidades: $noEncontradas no encontrada(s) y $sinRegistro sin registro.'),
          const SizedBox(height: 6),
          Text(fallas == 0 ? 'Instalaciones: todo en buen estado ✓' : 'Instalaciones: $fallas área(s) con observaciones.'),
          const SizedBox(height: 6),
          const Text('Se envía por correo con el formato de rondín (STX-FO-014).'),
          const SizedBox(height: 12),
          TextField(controller: notas, maxLines: 2, decoration: const InputDecoration(labelText: 'Notas (opcional)')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Seguir contando')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Terminar')),
        ],
      ),
    );
    final texto = notas.text;
    Future.delayed(const Duration(seconds: 1), notas.dispose);
    if (ok != true) return;
    try {
      await _db.rpc('cerrar_conteo', params: {'p_conteo': _abierto!['id'], 'p_notas': texto});
      _aviso('Conteo terminado y enviado por correo');
      await _cargar();
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Conteo de patio'),
        actions: [
          if (_puedeContar)
            IconButton(
              tooltip: 'Reportar falla o incidencia',
              icon: const Icon(Icons.campaign_outlined),
              onPressed: () => reportarIncidencia(context, tipo: 'falla_mecanica', origen: 'conteo'),
            ),
          IconButton(tooltip: 'Actualizar', onPressed: _cargar, icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: _abierto != null && _puedeContar
          ? FloatingActionButton.extended(
              onPressed: _agregarSinRegistro,
              icon: const Icon(Icons.add),
              label: const Text('No está en la lista'),
            )
          : null,
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: _abierto != null && _puedeContar ? _conteoEnCurso() : _inicio(),
                  ),
                ),
    );
  }

  Widget _inicio() {
    final tema = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_puedeContar)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(children: [
                Icon(Icons.fact_check_outlined, size: 64, color: tema.colorScheme.primary),
                const SizedBox(height: 8),
                Text('Conteo físico del patio', style: tema.textTheme.titleLarge),
                const SizedBox(height: 8),
                const Text(
                  'Recorre el patio y marca cada caja y tracto que veas. Al terminar, el sistema compara con '
                  'el inventario y avisa por correo si algo no coincide.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(onPressed: _iniciar, icon: const Icon(Icons.play_arrow), label: const Text('Iniciar conteo')),
              ]),
            ),
          ),
        if (_abierto != null && !_puedeContar)
          const Card(child: ListTile(leading: Icon(Icons.timelapse), title: Text('Hay un conteo en curso'))),
        const SizedBox(height: 8),
        Text('Conteos anteriores', style: tema.textTheme.titleMedium),
        if (_historial.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Todavía no hay conteos')),
        for (final c in _historial) _TarjetaConteo(c: c),
      ],
    );
  }

  Widget _conteoEnCurso() {
    final total = _items.length;
    final revisadas = _items.where((i) => i['encontrada'] != null).length;
    final faltanAreas = _areasFaltan;
    final listo = revisadas == total && faltanAreas == 0;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: 'unidades',
                  label: Text('Unidades\n${revisadas == total ? '✓ ' : ''}$revisadas/$total', textAlign: TextAlign.center),
                ),
                ButtonSegment(
                  value: 'rondin',
                  label: Text('Instalaciones\n${faltanAreas == 0 ? '✓ ' : ''}${_areas.length - faltanAreas}/${_areas.length}',
                      textAlign: TextAlign.center),
                ),
              ],
              selected: {_seccion},
              onSelectionChanged: (x) => setState(() => _seccion = x.first),
            ),
          ),
        ),
        Expanded(child: _seccion == 'unidades' ? _unidades() : _rondinLista()),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, _seccion == 'unidades' ? 72 : 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: listo ? _terminar : null,
                icon: const Icon(Icons.flag),
                label: Text(listo
                    ? 'Terminar conteo'
                    : [
                        if (revisadas < total) 'Faltan ${total - revisadas} unidades',
                        if (faltanAreas > 0) '$faltanAreas áreas',
                      ].join(' y ')),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _rondinLista() {
    final tema = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Text('Rondín de instalaciones (STX-FO-014)', style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        Text('Revisa cada área: buen estado, iluminación, cámara y limpieza. Si algo está mal, escribe qué.',
            style: tema.textTheme.bodySmall),
        const SizedBox(height: 8),
        for (final a in _areas)
          TarjetaAreaRondin(
            key: ValueKey('area-${a['id']}-${_rondin[(a['id'] as num).toInt()]?['marcado_en']}'),
            area: a,
            guardado: _rondin[(a['id'] as num).toInt()],
            onGuardar: (marcas, comentario) => _guardarArea((a['id'] as num).toInt(), marcas, comentario),
          ),
      ],
    );
  }

  Widget _unidades() {
    final tema = Theme.of(context);
    final total = _items.length;
    final revisadas = _items.where((i) => i['encontrada'] != null).length;
    final q = _busqueda.text.trim().toUpperCase();
    final filtros = {
      'pendientes': ('Por revisar', (Map i) => i['encontrada'] == null),
      'encontradas': ('Están', (Map i) => i['encontrada'] == true && i['en_sistema'] == true),
      'no': ('No están', (Map i) => i['encontrada'] == false),
      'extra': ('Sin registro', (Map i) => i['en_sistema'] != true),
      'todas': ('Todas', (Map i) => true),
    };
    final lista = _items.where(filtros[_filtro]!.$2).where((i) => (i['numero'] as String).contains(q)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Revisadas $revisadas de $total', style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(value: total == 0 ? 1 : revisadas / total, minHeight: 10),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _busqueda,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(isDense: true, labelText: 'Buscar número', prefixIcon: Icon(Icons.search)),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final e in filtros.entries)
                ChoiceChip(
                  label: Text('${e.value.$1} (${_items.where(e.value.$2).length})'),
                  selected: _filtro == e.key,
                  onSelected: (_) => setState(() => _filtro = e.key),
                ),
            ]),
          ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
            children: [
              if (lista.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Nada aquí'))),
              for (final i in lista)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(children: [
                      Icon(i['tipo'] == 'tractocamion' ? Icons.local_shipping_outlined : Icons.inventory_2_outlined),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(i['numero'] as String, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          if (i['linea'] != null) Text(i['linea'] as String, style: Theme.of(context).textTheme.bodySmall),
                          if (i['en_sistema'] != true)
                            const Text('Sin registro de entrada', style: TextStyle(color: Colors.deepOrange, fontSize: 12)),
                        ]),
                      ),
                      if (i['en_sistema'] == true) ...[
                        _BotonMarca(
                          texto: 'Está',
                          icono: Icons.check,
                          color: Colors.green,
                          activo: i['encontrada'] == true,
                          onTap: () => _marcar(i, true),
                        ),
                        const SizedBox(width: 6),
                        _BotonMarca(
                          texto: 'No está',
                          icono: Icons.close,
                          color: Colors.red,
                          activo: i['encontrada'] == false,
                          onTap: () => _marcar(i, false),
                        ),
                        IconButton(
                          tooltip: 'Reportar falla de esta unidad',
                          icon: const Icon(Icons.campaign_outlined, color: Colors.deepOrange),
                          onPressed: () => reportarIncidencia(context,
                              tipo: 'falla_mecanica',
                              unidadId: i['unidad_id'] as String?,
                              numero: i['numero'] as String?,
                              linea: i['linea'] as String?,
                              origen: 'conteo'),
                        ),
                      ] else
                        const Icon(Icons.add_location_alt, color: Colors.deepOrange),
                    ]),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

bool _areaBien(Map r) => r['buen_estado'] == true && r['iluminacion'] == true && r['camara'] == true && r['limpia'] == true;

const _revisionesRondin = ['Buen estado', 'Iluminación', 'Cámara', 'Limpia'];
const _camposRondin = ['buen_estado', 'iluminacion', 'camara', 'limpia'];

/// Una área del rondín: 4 revisiones P/O y comentario si algo está mal.
class TarjetaAreaRondin extends StatefulWidget {
  final Map<String, dynamic> area;
  final Map<String, dynamic>? guardado;
  final Future<bool> Function(List<bool> marcas, String comentario) onGuardar;
  const TarjetaAreaRondin({super.key, required this.area, required this.guardado, required this.onGuardar});

  @override
  State<TarjetaAreaRondin> createState() => TarjetaAreaRondinState();
}

class TarjetaAreaRondinState extends State<TarjetaAreaRondin> {
  late final List<bool?> _marcas =
      _camposRondin.map((c) => widget.guardado?[c] as bool?).toList();
  late final _comentario = TextEditingController(text: widget.guardado?['comentario'] as String? ?? '');
  late bool _editando = widget.guardado == null;
  bool _guardando = false;

  @override
  void dispose() {
    _comentario.dispose();
    super.dispose();
  }

  bool get _completa => _marcas.every((m) => m != null);
  bool get _todoBien => _marcas.every((m) => m == true);

  Future<void> _guardar() async {
    if (!_completa) return;
    if (!_todoBien && _comentario.text.trim().isEmpty) return;
    setState(() => _guardando = true);
    final ok = await widget.onGuardar(_marcas.cast<bool>(), _todoBien ? '' : _comentario.text);
    if (!mounted) return;
    setState(() {
      _guardando = false;
      if (ok) _editando = false;
    });
  }

  Future<void> _todoEnBuenEstado() async {
    setState(() {
      for (var i = 0; i < 4; i++) {
        _marcas[i] = true;
      }
    });
    await _guardar();
  }

  void _marcar(int i, bool bien) {
    setState(() => _marcas[i] = bien);
    // Si las 4 están bien, se guarda sola; si hay algo mal, falta el comentario
    if (_completa && _todoBien) _guardar();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final g = widget.guardado;
    final nombre = '${widget.area['orden']}. ${widget.area['nombre']}';

    if (!_editando && g != null) {
      final bien = _areaBien(g);
      return Card(
        child: ListTile(
          leading: Icon(bien ? Icons.check_circle : Icons.warning_amber_rounded, color: bien ? Colors.green : Colors.red),
          title: Text(nombre, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(bien
              ? 'Todo en buen estado'
              : [
                  for (final (i, c) in _camposRondin.indexed)
                    if (g[c] != true) 'Mal: ${_revisionesRondin[i].toLowerCase()}',
                  if (g['comentario'] != null) '"${g['comentario']}"',
                ].join(' · ')),
          trailing: TextButton(onPressed: () => setState(() => _editando = true), child: const Text('Cambiar')),
        ),
      );
    }

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tema.colorScheme.primary, width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(nombre, style: tema.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold))),
            if (_guardando)
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            else
              TextButton.icon(
                onPressed: _todoEnBuenEstado,
                icon: const Icon(Icons.done_all, color: Colors.green),
                label: const Text('Todo bien'),
              ),
          ]),
          for (final (i, r) in _revisionesRondin.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                Expanded(child: Text(r)),
                _BotonMarca(texto: 'Bien', icono: Icons.check, color: Colors.green, activo: _marcas[i] == true,
                    onTap: () => _marcar(i, true)),
                const SizedBox(width: 6),
                _BotonMarca(texto: 'Mal', icono: Icons.close, color: Colors.red, activo: _marcas[i] == false,
                    onTap: () => _marcar(i, false)),
              ]),
            ),
          if (_marcas.contains(false)) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _comentario,
              maxLines: 2,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: '¿Qué está mal? *', hintText: 'Ej. baches en subida, lámpara fundida'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Row(children: [
              IconButton(
                tooltip: 'Reportar como incidencia',
                icon: const Icon(Icons.campaign_outlined, color: Colors.deepOrange),
                onPressed: () => reportarIncidencia(context, tipo: 'otro', origen: 'conteo'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: !_completa || _comentario.text.trim().isEmpty || _guardando ? null : _guardar,
                  child: Text(!_completa ? 'Marca las 4 revisiones' : 'Guardar área', textAlign: TextAlign.center),
                ),
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _BotonMarca extends StatelessWidget {
  final String texto;
  final IconData icono;
  final Color color;
  final bool activo;
  final VoidCallback onTap;
  const _BotonMarca({required this.texto, required this.icono, required this.color, required this.activo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: activo ? color : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icono, size: 18, color: activo ? Colors.white : color),
            const SizedBox(width: 4),
            Text(texto, style: TextStyle(color: activo ? Colors.white : color, fontWeight: FontWeight.bold)),
          ]),
        ),
      ),
    );
  }
}

class _TarjetaConteo extends StatelessWidget {
  final Map<String, dynamic> c;
  const _TarjetaConteo({required this.c});

  @override
  Widget build(BuildContext context) {
    final no = (c['no_encontradas'] as num?)?.toInt() ?? 0;
    final extra = (c['sin_registro'] as num?)?.toInt() ?? 0;
    final ok = no + extra == 0;
    final rondin = (c['rondin_revisadas'] as num?)?.toInt() ?? 0;
    final fallas = (c['rondin_fallas'] as num?)?.toInt() ?? 0;
    return Card(
      child: ListTile(
        onTap: () => Navigator.push(
            context, MaterialPageRoute<void>(builder: (_) => DetalleConteoScreen(conteo: c))),
        trailing: const Icon(Icons.chevron_right),
        leading: Icon(ok && fallas == 0 ? Icons.verified : Icons.warning_amber_rounded,
            color: ok && fallas == 0 ? Colors.green : Colors.red),
        title: Text('${fechaHora(DateTime.parse(c['cerrado_en'] as String))} · ${c['cerrado_por'] ?? ''}'),
        subtitle: Text([
          ok
              ? 'Sin diferencias · ${c['encontradas']} unidades'
              : '$no no encontrada(s) · $extra sin registro${c['notas'] == null ? '' : '\n${c['notas']}'}',
          if (rondin > 0) fallas == 0 ? 'Instalaciones en buen estado' : 'Instalaciones: $fallas área(s) con observaciones',
        ].join('\n')),
      ),
    ).animate().fadeIn();
  }
}


/// Detalle de un conteo terminado: qué faltó, qué sobró y qué se encontró.
class DetalleConteoScreen extends StatelessWidget {
  final Map<String, dynamic> conteo;
  const DetalleConteoScreen({super.key, required this.conteo});

  static Future<List<Map<String, dynamic>>> _items(String id) async =>
      await Supabase.instance.client.from('conteo_items').select().eq('conteo_id', id).order('numero');

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('Conteo ${fechaHora(DateTime.parse(conteo['cerrado_en'] as String))}')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _items(conteo['id'] as String),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          if (snap.hasError) return Center(child: Text(mensajeDeError(snap.error!)));
          final items = snap.data!;
          final no = items.where((i) => i['en_sistema'] == true && i['encontrada'] == false).toList();
          final extra = items.where((i) => i['en_sistema'] != true).toList();
          final si = items.where((i) => i['en_sistema'] == true && i['encontrada'] == true).toList();
          Widget grupo(String titulo, Color color, IconData icono, String explica, List<Map<String, dynamic>> lista) => Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(icono, color: color),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('$titulo (${lista.length})',
                            style: tema.textTheme.titleMedium?.copyWith(color: color, fontWeight: FontWeight.bold)),
                      ),
                    ]),
                    Text(explica, style: tema.textTheme.bodySmall),
                    const SizedBox(height: 8),
                    if (lista.isEmpty) const Text('Ninguna'),
                    for (final i in lista)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(i['tipo'] == 'tractocamion' ? Icons.local_shipping_outlined : Icons.inventory_2_outlined),
                        title: Text(i['numero'] as String, style: const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text([
                          if (i['linea'] != null) i['linea'],
                          if (i['marcado_en'] != null) 'marcada ${hora(DateTime.parse(i['marcado_en'] as String))}',
                        ].join(' · ')),
                      ),
                  ]),
                ),
              );
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Card(
                    child: ListTile(
                      title: Text('Hizo el conteo: ${conteo['cerrado_por'] ?? conteo['iniciado_por'] ?? ''}'),
                      subtitle: Text('En sistema: ${conteo['en_sistema']} · encontradas: ${conteo['encontradas']}'
                          '${conteo['notas'] != null ? '\nNotas: ${conteo['notas']}' : ''}'),
                    ),
                  ),
                  _RondinDetalle(conteoId: conteo['id'] as String),
                  grupo('En el sistema pero NO se encontraron', Colors.red, Icons.search_off,
                      'Posible salida sin registrar o unidad mal ubicada', no),
                  grupo('Encontradas SIN registro de entrada', Colors.deepOrange, Icons.add_location_alt,
                      'Posible entrada sin registrar', extra),
                  grupo('Encontradas', Colors.green, Icons.check_circle_outline, 'Coinciden con el sistema', si),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Rondín de instalaciones de un conteo terminado.
class _RondinDetalle extends StatelessWidget {
  final String conteoId;
  const _RondinDetalle({required this.conteoId});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: Supabase.instance.client.from('conteo_rondin').select('*, rondin_areas(orden)').eq('conteo_id', conteoId),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (snap.hasError) return Text(mensajeDeError(snap.error!));
        final filas = [...snap.data!]
          ..sort((a, b) => ((a['rondin_areas']?['orden'] as num?) ?? 0).compareTo((b['rondin_areas']?['orden'] as num?) ?? 0));
        if (filas.isEmpty) return const SizedBox.shrink(); // conteos de antes del rondín
        final malas = filas.where((r) => !_areaBien(r)).length;
        final color = malas == 0 ? Colors.green : Colors.red;
        Widget marca(bool? b) => SizedBox(
              width: 30,
              child: Text(b == true ? 'P' : 'O',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.bold, color: b == true ? Colors.green : Colors.red)),
            );
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.apartment, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      malas == 0 ? 'Instalaciones: todo en buen estado' : 'Instalaciones: $malas área(s) con observaciones',
                      style: tema.textTheme.titleMedium?.copyWith(color: color, fontWeight: FontWeight.bold)),
                ),
              ]),
              Text('P = bien · O = mal  (estado · iluminación · cámara · limpia)', style: tema.textTheme.bodySmall),
              const SizedBox(height: 8),
              for (final r in filas) ...[
                Row(children: [
                  Expanded(child: Text('${r['rondin_areas']?['orden'] ?? ''}. ${r['area']}')),
                  for (final c in _camposRondin) marca(r[c] as bool?),
                ]),
                if (r['comentario'] != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 16, bottom: 4),
                    child: Text(r['comentario'] as String, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ),
              ],
            ]),
          ),
        );
      },
    );
  }
}
