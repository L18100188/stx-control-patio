import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso;
import 'datos_ops.dart';
import 'lista_pegada.dart';

/// Pegar la lista de asignaciones (correo de Millennial, Excel): cada renglón
/// se vuelve un movimiento con su tracto y operadores ya buscados.
class PegarListaScreen extends StatefulWidget {
  final FuenteOps fuente;
  final String? textoInicial; // pruebas
  final String area; // americano: listas de Millennial · nacional: asignaciones de TSI
  const PegarListaScreen({super.key, this.fuente = const FuenteOps(), this.textoInicial, this.area = 'americano'});

  @override
  State<PegarListaScreen> createState() => _PegarListaScreenState();
}

class _Renglon {
  final List<String> celdas;
  Fila? unidad;
  final List<Fila> operadores = [];
  final List<String> sinEncontrar = [];
  bool incluir = true;
  String? resultado; // folio guardado o error
  bool error = false;
  _Renglon(this.celdas);
}

class _PegarListaScreenState extends State<PegarListaScreen> {
  final _texto = TextEditingController();
  late String _tipo = widget.area == 'nacional' ? 'viaje_nacional' : 'cruce_b1';
  String? _lineaId;
  ListaPegada? _lista;
  List<CampoLista> _columnas = [];
  List<_Renglon> _renglones = [];
  Fila? _recursos;
  bool _guardando = false;

  FuenteOps get _f => widget.fuente;

  @override
  void initState() {
    super.initState();
    _texto.text = widget.textoInicial ?? '';
    _cargarRecursos();
  }

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  Future<void> _cargarRecursos() async {
    try {
      final r = await _f.recursos(DateTime.now(), widget.area);
      if (!mounted) return;
      setState(() {
        _recursos = r;
        _lineaId ??= _de('lineas')
            .where((l) => normal('${l['nombre']}') == (widget.area == 'nacional' ? 'STX' : 'MILLENNIAL'))
            .firstOrNull?['id'] as String?;
      });
      if (_texto.text.trim().isNotEmpty) _leer();
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  List<Fila> _de(String k) => [for (final x in (_recursos?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Future<void> _pegar() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null) {
      _texto.text = d!.text!;
      _leer();
    }
  }

  void _leer() {
    final l = leerLista(_texto.text);
    setState(() {
      _lista = l;
      _columnas = [...l.columnas];
      _buscar();
    });
  }

  String _celda(_Renglon r, CampoLista c) {
    final i = _columnas.indexOf(c);
    return i < 0 || i >= r.celdas.length ? '' : r.celdas[i].trim();
  }

  void _buscar() {
    final unidades = _de('unidades');
    final operadores = _de('operadores');
    _renglones = [
      for (final f in _lista?.filas ?? const <List<String>>[])
        _Renglon(f)
    ];
    for (final r in _renglones) {
      final u = normal(_celda(r, CampoLista.unidad));
      r.unidad = u.isEmpty ? null : unidades.where((x) => normal('${x['numero']}') == u).firstOrNull;
      if (u.isNotEmpty && r.unidad == null) r.sinEncontrar.add('Tracto $u');
      for (final n in partirTeam(_celda(r, CampoLista.team))) {
        final o = buscarPorNombre<Fila>(n, operadores, (x) => '${x['nombre']}');
        if (o != null) {
          r.operadores.add(o);
        } else {
          r.sinEncontrar.add('Operador $n');
        }
      }
      if (_celda(r, CampoLista.caja).isEmpty) r.incluir = false;
    }
  }

  Fila _datos(_Renglon r, {bool conAsignacion = true}) {
    final hoy = DateTime.now();
    final fecha = leerFecha(_celda(r, CampoLista.fecha), hoy) ?? DateTime(hoy.year, hoy.month, hoy.day);
    final lineaTexto = _celda(r, CampoLista.linea);
    final linea = lineaTexto.isEmpty
        ? _lineaId
        : (_de('lineas').where((l) => normal('${l['nombre']}') == normal(lineaTexto)).firstOrNull?['id'] as String? ?? _lineaId);
    final extra = [
      if (_celda(r, CampoLista.linea).isNotEmpty && linea == _lineaId && normal(lineaTexto) != normal(_nombreLinea(_lineaId)))
        'Línea en la lista: $lineaTexto',
      if (r.sinEncontrar.isNotEmpty) 'No encontrados: ${r.sinEncontrar.join(', ')}',
    ];
    return {
      'tipo': _tipo,
      'area': widget.area,
      'ref_externa': _celda(r, CampoLista.viaje),
      'sentido': 'expo',
      'carga': 'cargada',
      'linea_id': linea,
      'caja': _celda(r, CampoLista.caja),
      'caja_placas': _celda(r, CampoLista.placas),
      'caja_vin': _celda(r, CampoLista.vin),
      'guia': _celda(r, CampoLista.guia),
      'cliente': _celda(r, CampoLista.cliente),
      'origen': _celda(r, CampoLista.origen).isEmpty ? 'STX' : _celda(r, CampoLista.origen),
      'destino': _celda(r, CampoLista.destino),
      'fecha': fechaIso(fecha),
      'hora_cita': leerHora(_celda(r, CampoLista.hora)),
      if (conAsignacion && r.unidad != null) 'unidad_id': r.unidad!['id'],
      if (conAsignacion && r.operadores.isNotEmpty) 'operador_id': r.operadores.first['id'],
      if (conAsignacion && r.operadores.length > 1 && _tipo == 'cruce_b1') 'operador2_id': r.operadores[1]['id'],
      if (_tipo == 'cruce_b1') 'autorizo': 'Lista de Millennial',
      if (_tipo == 'cruce_b1') 'autorizo_medio': 'Correo',
      'notas': extra.join('. '),
    };
  }

  String _nombreLinea(String? id) => '${_de('lineas').where((l) => l['id'] == id).firstOrNull?['nombre'] ?? ''}';

  Future<void> _crear() async {
    setState(() => _guardando = true);
    var ok = 0, sinAsignar = 0, fallas = 0;
    for (final r in _renglones.where((r) => r.incluir && r.resultado == null)) {
      try {
        final g = await _f.guardar(_datos(r));
        r.resultado = '${g['folio']}';
        ok++;
      } catch (e) {
        // Con bloqueo (taller, documentos, jornada): se guarda sin asignar
        final msj = mensajeDeError(e);
        if (msj.contains('No se puede asignar')) {
          try {
            final g = await _f.guardar(_datos(r, conAsignacion: false));
            r.resultado = '${g['folio']} sin asignar: ${msj.replaceFirst('No se puede asignar: ', '').split('. ').first}';
            r.error = true;
            sinAsignar++;
            continue;
          } catch (e2) {
            r.resultado = mensajeDeError(e2);
          }
        } else {
          r.resultado = msj;
        }
        r.error = true;
        fallas++;
      }
      if (mounted) setState(() {});
    }
    if (!mounted) return;
    setState(() => _guardando = false);
    avisar(context, '$ok creados${sinAsignar > 0 ? ', $sinAsignar sin asignar' : ''}${fallas > 0 ? ', $fallas con error' : ''}');
  }

  @override
  Widget build(BuildContext context) {
    final aCrear = _renglones.where((r) => r.incluir && r.resultado == null).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Pegar lista de asignaciones')),
      body: _recursos == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
              const Text('Copia la tabla del correo o de Excel (con o sin encabezados) y pégala aquí. '
                  'Cada renglón se vuelve un movimiento; el tracto y los operadores se buscan solos.'),
              const SizedBox(height: 8),
              TextField(
                controller: _texto,
                minLines: 4,
                maxLines: 8,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                decoration: InputDecoration(
                  labelText: 'Lista',
                  alignLabelWithHint: true,
                  suffixIcon: IconButton(tooltip: 'Pegar', icon: const Icon(Icons.content_paste), onPressed: _pegar),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (widget.area == 'nacional')
                  const Chip(avatar: Icon(Icons.route, size: 18), label: Text('Viaje nacional'))
                else
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'cruce_b1', label: Text('B1')),
                    ButtonSegment(value: 'cruce_transfer', label: Text('Transfer')),
                    ButtonSegment(value: 'colocacion', label: Text('Colocación')),
                  ],
                  selected: {_tipo},
                  onSelectionChanged: (s) => setState(() => _tipo = s.first),
                ),
                DropdownButton<String?>(
                  value: _lineaId,
                  hint: const Text('Línea'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Sin línea')),
                    for (final l in _de('lineas')) DropdownMenuItem(value: '${l['id']}', child: Text('${l['nombre']}')),
                  ],
                  onChanged: (v) => setState(() => _lineaId = v),
                ),
                FilledButton.tonalIcon(onPressed: _leer, icon: const Icon(Icons.table_view), label: const Text('Leer lista')),
              ]),
              if (_lista != null && _lista!.numColumnas > 0) ...[
                const SizedBox(height: 12),
                Text(_lista!.conEncabezado ? 'Columnas reconocidas por el encabezado' : 'Sin encabezado: revisa qué es cada columna',
                    style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (var i = 0; i < _columnas.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: DropdownButton<CampoLista>(
                          value: _columnas[i],
                          items: [for (final c in CampoLista.values) DropdownMenuItem(value: c, child: Text('${i + 1}: ${c.titulo}'))],
                          onChanged: (v) => setState(() {
                            _columnas[i] = v ?? CampoLista.ignorar;
                            _buscar();
                          }),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(height: 8),
                Text('${_renglones.length} renglones', style: Theme.of(context).textTheme.titleSmall),
                for (final r in _renglones) _tarjeta(r),
              ],
            ]),
      bottomNavigationBar: aCrear == 0
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: _guardando ? null : _crear,
                  icon: _guardando
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.playlist_add_check),
                  label: Text('Crear $aCrear movimiento${aCrear == 1 ? '' : 's'}'),
                ),
              ),
            ),
    );
  }

  Widget _tarjeta(_Renglon r) {
    final caja = _celda(r, CampoLista.caja);
    final bloqueos = [
      if (r.unidad != null) ...(((r.unidad!['revision'] as Map?)?['bloqueos'] as List?) ?? const []),
      for (final o in r.operadores) ...(((o['revision'] as Map?)?['bloqueos'] as List?) ?? const []),
    ];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: CheckboxListTile(
        value: r.incluir,
        onChanged: r.resultado != null || caja.isEmpty ? null : (v) => setState(() => r.incluir = v ?? false),
        title: Text([
          caja.isEmpty ? 'Sin caja' : 'Caja $caja',
          if (_celda(r, CampoLista.guia).isNotEmpty) _celda(r, CampoLista.guia),
          if (_celda(r, CampoLista.destino).isNotEmpty) '→ ${_celda(r, CampoLista.destino)}',
        ].join(' · ')),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text([
            r.unidad == null ? 'Sin tracto' : 'Tracto ${r.unidad!['numero']}',
            if (r.operadores.isNotEmpty) r.operadores.map((o) => o['nombre']).join(' / '),
          ].join(' · ')),
          if (r.sinEncontrar.isNotEmpty)
            Text('No encontrado: ${r.sinEncontrar.join(', ')}', style: const TextStyle(color: Color(0xFFEF6C00))),
          for (final b in bloqueos) Text('$b', style: const TextStyle(color: Color(0xFFC62828))),
          if (r.resultado != null)
            Text(r.resultado!,
                style: TextStyle(fontWeight: FontWeight.w600, color: r.error ? const Color(0xFFC62828) : const Color(0xFF2E7D32))),
        ]),
      ),
    );
  }
}
