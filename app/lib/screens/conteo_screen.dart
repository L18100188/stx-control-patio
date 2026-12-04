import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositorio.dart';
import '../data/tiempo_real.dart';
import '../models/perfil.dart';
import '../util.dart';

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
  EscuchaCambios? _escucha;

  bool get _puedeContar => widget.perfil.puedeOperar;

  @override
  void initState() {
    super.initState();
    _cargar();
    try {
      // Si dos guardias cuentan a la vez, ven lo que marca el otro
      _escucha = EscuchaCambios('conteo', ['conteo_items'], () {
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
      if (!mounted) return;
      setState(() {
        _abierto = abierto;
        _items = items;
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

  Future<void> _marcar(String numero, bool encontrada, {String tipo = 'caja'}) async {
    // Se marca de inmediato en pantalla y luego se guarda
    setState(() {
      for (final i in _items) {
        if (i['numero'] == numero) i['encontrada'] = encontrada;
      }
    });
    try {
      await _db.rpc('marcar_conteo', params: {
        'p_conteo': _abierto!['id'],
        'p_numero': numero,
        'p_encontrada': encontrada,
        'p_tipo': tipo,
      });
    } catch (e) {
      _aviso(mensajeDeError(e));
      _cargar(silencioso: true);
    }
  }

  Future<void> _agregarSinRegistro() async {
    final c = TextEditingController();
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
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Agregar')),
          ],
        ),
      ),
    );
    final numero = c.text.trim().toUpperCase();
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (ok != true || numero.isEmpty) return;
    try {
      await _db.rpc('marcar_conteo', params: {
        'p_conteo': _abierto!['id'],
        'p_numero': numero,
        'p_encontrada': true,
        'p_tipo': tipo,
      });
      await _cargar(silencioso: true);
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  Future<void> _terminar() async {
    final noEncontradas = _items.where((i) => i['en_sistema'] == true && i['encontrada'] == false).length;
    final sinRegistro = _items.where((i) => i['en_sistema'] != true).length;
    final notas = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('¿Terminar el conteo?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(noEncontradas + sinRegistro == 0
              ? 'Todo coincide con el sistema ✓'
              : 'Diferencias: $noEncontradas no encontrada(s) y $sinRegistro sin registro.\n'
                  'Se avisará por correo.'),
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
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _cargar, icon: const Icon(Icons.refresh))],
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 160),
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
                          onTap: () => _marcar(i['numero'] as String, true),
                        ),
                        const SizedBox(width: 6),
                        _BotonMarca(
                          texto: 'No está',
                          icono: Icons.close,
                          color: Colors.red,
                          activo: i['encontrada'] == false,
                          onTap: () => _marcar(i['numero'] as String, false),
                        ),
                      ] else
                        const Icon(Icons.add_location_alt, color: Colors.deepOrange),
                    ]),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 72),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: revisadas == total ? _terminar : null,
                icon: const Icon(Icons.flag),
                label: Text(revisadas == total ? 'Terminar conteo' : 'Faltan ${total - revisadas} por revisar'),
              ),
            ),
          ),
        ),
      ],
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
    return Card(
      child: ListTile(
        leading: Icon(ok ? Icons.verified : Icons.warning_amber_rounded, color: ok ? Colors.green : Colors.red),
        title: Text('${fechaHora(DateTime.parse(c['cerrado_en'] as String))} · ${c['cerrado_por'] ?? ''}'),
        subtitle: Text(ok
            ? 'Sin diferencias · ${c['encontradas']} unidades'
            : '$no no encontrada(s) · $extra sin registro${c['notas'] == null ? '' : '\n${c['notas']}'}'),
      ),
    ).animate().fadeIn();
  }
}
