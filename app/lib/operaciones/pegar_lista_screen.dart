import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/elegir_archivo.dart';
import '../data/leer_xlsx.dart';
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

/// Un nombre o número de la lista con sus posibles coincidencias.
class _Busqueda {
  final String tipo; // operador | unidad
  final String texto;
  final List<Fila> opciones;
  Fila? elegido;
  _Busqueda(this.tipo, this.texto, this.opciones) : elegido = opciones.length == 1 ? opciones.first : null;
  bool get duda => elegido == null && opciones.length > 1;
  bool get falta => elegido == null && opciones.isEmpty;
}

class _Renglon {
  final List<String> celdas;
  _Busqueda? unidad;
  bool pendiente = false; // la lista dice PEND: sin tracto todavía
  final List<_Busqueda> operadores = [];
  bool incluir = true;
  String? resultado; // folio guardado o error
  bool error = false;
  _Renglon(this.celdas);

  Fila? get tracto => unidad?.elegido;
  List<Fila> get ops => [for (final o in operadores) ?o.elegido];
  List<String> get sinEncontrar => [
        if (unidad?.falta == true) 'Tracto ${unidad!.texto}',
        for (final o in operadores)
          if (o.falta) 'Operador ${o.texto}',
      ];
  List<_Busqueda> get dudas => [if (unidad?.duda == true) unidad!, for (final o in operadores) if (o.duda) o];
}

/// Primera hoja de un Excel como texto separado por tabuladores.
String textoDeExcel(List<int> bytes) {
  final Excel x;
  try {
    x = Excel.decodeBytes(bytes);
  } catch (_) {
    // Archivos que el paquete no abre (formato en columnas enteras, etc.)
    return leerXlsxComoTexto(bytes);
  }
  final hoja = x.tables.values.firstOrNull;
  if (hoja == null) return '';
  String celda(Data? d) {
    final v = d?.value;
    if (v == null) return '';
    if (v is DoubleCellValue && v.value == v.value.roundToDouble()) return v.value.toInt().toString();
    if (v is DateCellValue) return '${v.day.toString().padLeft(2, '0')}/${v.month.toString().padLeft(2, '0')}/${v.year}';
    return v.toString().replaceAll(RegExp(r'[\t\r\n]+'), ' ').trim();
  }
  return [
    for (final fila in hoja.rows)
      if (fila.any((c) => celda(c).isNotEmpty)) fila.map(celda).join('\t')
  ].join('\n');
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
        _lineaId ??= _lineas
            .where((l) => normal('${l['nombre']}') == (widget.area == 'nacional' ? 'STX' : 'MILLENNIAL'))
            .firstOrNull?['id'] as String?;
      });
      if (_texto.text.trim().isNotEmpty) _leer();
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  List<Fila> _de(String k) => [for (final x in (_recursos?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Future<void> _subirExcel() async {
    final a = await elegirArchivo(const ['xlsx', 'xls', 'csv', 'txt']);
    if (a == null) return;
    try {
      final n = a.nombre.toLowerCase();
      _texto.text = n.endsWith('.xlsx') || n.endsWith('.xls') ? textoDeExcel(a.bytes) : String.fromCharCodes(a.bytes);
      _leer();
    } catch (e) {
      if (mounted) avisar(context, 'No se pudo leer el archivo: ${mensajeDeError(e)}');
    }
  }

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

  /// Lo que ya se eligió antes para ese texto (la app lo recuerda).
  Fila? _alias(String tipo, String texto, List<Fila> opciones) {
    final t = normal(texto);
    final a = _de('alias').where((a) => a['tipo'] == tipo && normal('${a['texto']}') == t).firstOrNull;
    return a == null ? null : opciones.where((o) => o['id'] == a['ref_id']).firstOrNull;
  }

  _Busqueda _busqueda(String tipo, String texto, List<Fila> opciones) {
    final recordado = _alias(tipo, texto, opciones);
    if (recordado != null) return _Busqueda(tipo, texto, [recordado]);
    return _Busqueda(
        tipo,
        texto,
        tipo == 'unidad'
            ? candidatosUnidad<Fila>(texto, opciones, (x) => '${x['numero']}')
            : candidatosPorNombre<Fila>(texto, opciones, (x) => '${x['nombre']}'));
  }

  void _buscar() {
    final unidades = _de('unidades');
    final operadores = _de('operadores');
    _renglones = [
      for (final f in _lista?.filas ?? const <List<String>>[])
        _Renglon(f)
    ];
    for (final r in _renglones) {
      final u = _celda(r, CampoLista.unidad);
      if (esPendiente(u)) {
        r.pendiente = true;
      } else if (normal(u).isNotEmpty) {
        r.unidad = _busqueda('unidad', u, unidades);
      }
      for (final n in partirTeam(_celda(r, CampoLista.team))) {
        r.operadores.add(_busqueda('operador', n, operadores));
      }
      if (_celda(r, CampoLista.caja).isEmpty) r.incluir = false;
    }
  }

  /// Elige el operador o tracto correcto y lo recuerda para las siguientes listas.
  Future<void> _resolver(_Busqueda b) async {
    final todos = b.tipo == 'unidad' ? _de('unidades') : _de('operadores');
    final nombre = b.tipo == 'unidad' ? (Fila x) => '${x['numero']}' : (Fila x) => '${x['nombre']}';
    final r = await showModalBottomSheet<Fila>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ElegirDeLista(
        titulo: b.tipo == 'unidad' ? 'Tracto "${b.texto}"' : 'Operador "${b.texto}"',
        sugeridos: b.opciones,
        todos: todos,
        nombre: nombre,
        detalle: (x) => [if (x['linea'] != null) '${x['linea']}', if (x['operador_asignado'] != null) 'Opera ${x['operador_asignado']}']
            .join(' · '),
      ),
    );
    if (r == null || !mounted) return;
    setState(() => b.elegido = r);
    // Los demás renglones con el mismo texto toman la misma elección
    for (final x in _renglones) {
      for (final o in [?x.unidad, ...x.operadores]) {
        if (o.tipo == b.tipo && normal(o.texto) == normal(b.texto) && o.elegido == null) o.elegido = r;
      }
    }
    setState(() {});
    try {
      await _f.guardarAlias(b.tipo, b.texto, '${r['id']}');
    } catch (_) {}
  }

  Fila _datos(_Renglon r, {bool conAsignacion = true}) {
    final hoy = DateTime.now();
    final fecha = leerFecha(_celda(r, CampoLista.fecha), hoy) ?? DateTime(hoy.year, hoy.month, hoy.day);
    final lineaTexto = _celda(r, CampoLista.linea);
    final linea = lineaTexto.isEmpty
        ? _lineaId
        : (_lineas.where((l) => normal('${l['nombre']}') == normal(lineaTexto)).firstOrNull?['id'] as String? ?? _lineaId);
    final extra = [
      if (_celda(r, CampoLista.linea).isNotEmpty && linea == _lineaId && normal(lineaTexto) != normal(_nombreLinea(_lineaId)))
        'Línea en la lista: $lineaTexto',
      if (r.pendiente) 'Tracto pendiente en la lista',
      if (r.sinEncontrar.isNotEmpty) 'No encontrados: ${r.sinEncontrar.join(', ')}',
      if (r.dudas.isNotEmpty) 'Sin elegir: ${r.dudas.map((d) => d.texto).join(', ')}',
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
      if (conAsignacion && r.tracto != null) 'unidad_id': r.tracto!['id'],
      if (conAsignacion && r.ops.isNotEmpty) 'operador_id': r.ops.first['id'],
      if (conAsignacion && r.ops.length > 1 && _tipo == 'cruce_b1') 'operador2_id': r.ops[1]['id'],
      if (_tipo == 'cruce_b1') 'autorizo': 'Lista de Millennial',
      if (_tipo == 'cruce_b1') 'autorizo_medio': 'Correo',
      'notas': extra.join('. '),
    };
  }

  /// Listas de cruces: solo las líneas "excepción" registradas (Millennial, Jigsaw…).
  List<Fila> get _lineas => [
        for (final l in _de('lineas'))
          if (widget.area == 'nacional' || l['grupo'] == null || l['grupo'] == 'excepcion') l
      ];

  String _nombreLinea(String? id) => '${_de('lineas').where((l) => l['id'] == id).firstOrNull?['nombre'] ?? ''}';

  Future<void> _crear() async {
    final porElegir = _renglones.where((r) => r.incluir && r.resultado == null && r.dudas.isNotEmpty).length;
    if (porElegir > 0) {
      final seguir = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Faltan elecciones'),
          content: Text('$porElegir renglón(es) tienen un tracto u operador que se parece a varios. '
              'Si sigues, se crean sin esa asignación.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Elegir primero')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Crear así')),
          ],
        ),
      );
      if (seguir != true) return;
    }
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
              const Text('Copia la tabla del correo y pégala aquí, o sube el Excel (con o sin encabezados). '
                  'Cada renglón se vuelve un movimiento; el tracto y los operadores se buscan solos. '
                  'Si un nombre o un número se parece a varios, toca el renglón para elegir: la app lo recuerda.'),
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
                    for (final l in _lineas) DropdownMenuItem(value: '${l['id']}', child: Text('${l['nombre']}')),
                  ],
                  onChanged: (v) => setState(() => _lineaId = v),
                ),
                FilledButton.tonalIcon(onPressed: _leer, icon: const Icon(Icons.table_view), label: const Text('Leer lista')),
                OutlinedButton.icon(onPressed: _subirExcel, icon: const Icon(Icons.upload_file), label: const Text('Subir Excel')),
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
                Text(
                    '${_renglones.length} renglones'
                    '${_renglones.any((r) => r.dudas.isNotEmpty) ? ' · ${_renglones.where((r) => r.dudas.isNotEmpty).length} por elegir' : ''}',
                    style: Theme.of(context).textTheme.titleSmall),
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
      if (r.tracto != null) ...(((r.tracto!['revision'] as Map?)?['bloqueos'] as List?) ?? const []),
      for (final o in r.ops) ...(((o['revision'] as Map?)?['bloqueos'] as List?) ?? const []),
    ];
    Widget busqueda(_Busqueda b, String etiqueta) {
      final color = b.elegido != null ? null : (b.duda ? const Color(0xFF6A1B9A) : const Color(0xFFEF6C00));
      final textoB = b.elegido != null
          ? '$etiqueta ${b.tipo == 'unidad' ? b.elegido!['numero'] : b.elegido!['nombre']}'
          : (b.duda ? '$etiqueta "${b.texto}": ¿cuál? (${b.opciones.length})' : '$etiqueta "${b.texto}": no encontrado');
      return InkWell(
        onTap: r.resultado != null ? null : () => _resolver(b),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Icon(b.elegido != null ? Icons.check_circle_outline : (b.duda ? Icons.help_outline : Icons.search_off),
                size: 16, color: color ?? const Color(0xFF2E7D32)),
            const SizedBox(width: 4),
            Flexible(child: Text(textoB, style: TextStyle(color: color, fontWeight: color == null ? null : FontWeight.w600))),
            if (r.resultado == null && b.elegido == null) ...[
              const SizedBox(width: 4),
              Text('Elegir', style: TextStyle(color: Theme.of(context).colorScheme.primary)),
            ],
          ]),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: CheckboxListTile(
        value: r.incluir,
        onChanged: r.resultado != null || caja.isEmpty ? null : (v) => setState(() => r.incluir = v ?? false),
        title: Text([
          caja.isEmpty ? 'Sin caja' : 'Caja $caja',
          if (_celda(r, CampoLista.guia).isNotEmpty) _celda(r, CampoLista.guia),
          if (_celda(r, CampoLista.origen).isNotEmpty) _celda(r, CampoLista.origen),
          if (_celda(r, CampoLista.destino).isNotEmpty) '→ ${_celda(r, CampoLista.destino)}',
        ].join(' · ')),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (r.pendiente)
            const Text('Tracto pendiente (PEND): se crea sin tracto', style: TextStyle(color: Color(0xFF0277BD)))
          else if (r.unidad == null)
            const Text('Sin tracto')
          else
            busqueda(r.unidad!, 'Tracto'),
          for (final o in r.operadores) busqueda(o, 'Operador'),
          for (final b in bloqueos) Text('$b', style: const TextStyle(color: Color(0xFFC62828))),
          if (r.resultado != null)
            Text(r.resultado!,
                style: TextStyle(fontWeight: FontWeight.w600, color: r.error ? const Color(0xFFC62828) : const Color(0xFF2E7D32))),
        ]),
      ),
    );
  }
}

/// Elegir el operador o tracto correcto: primero los parecidos, luego todos.
class _ElegirDeLista extends StatefulWidget {
  final String titulo;
  final List<Fila> sugeridos;
  final List<Fila> todos;
  final String Function(Fila) nombre;
  final String Function(Fila) detalle;
  const _ElegirDeLista({required this.titulo, required this.sugeridos, required this.todos, required this.nombre, required this.detalle});

  @override
  State<_ElegirDeLista> createState() => _ElegirDeListaState();
}

class _ElegirDeListaState extends State<_ElegirDeLista> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = normal(_q);
    final ids = {for (final s in widget.sugeridos) s['id']};
    final resto = [
      for (final x in widget.todos)
        if (!ids.contains(x['id']) && q.isNotEmpty && normal(widget.nombre(x)).contains(q)) x
    ];
    Widget fila(Fila x) => ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: Text(widget.nombre(x)),
          subtitle: Text(widget.detalle(x)),
          onTap: () => Navigator.pop(context, x),
        );
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text(widget.titulo, style: Theme.of(context).textTheme.titleMedium)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar otro'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView(children: [
            if (widget.sugeridos.isNotEmpty)
              const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 0), child: Text('Parecidos')),
            for (final x in widget.sugeridos) fila(x),
            if (resto.isNotEmpty) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text('Otros')),
            for (final x in resto.take(30)) fila(x),
            if (widget.sugeridos.isEmpty && resto.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Escribe para buscar'))),
          ]),
        ),
      ]),
    );
  }
}
