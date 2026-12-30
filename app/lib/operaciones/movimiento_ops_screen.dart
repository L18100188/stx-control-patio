import 'dart:async';

import 'package:flutter/material.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso;
import 'datos_ops.dart';

/// Alta, edición o copia de un movimiento. Revisa la disponibilidad
/// (caseta, taller, documentos y jornada) mientras se captura.
class MovimientoOpsScreen extends StatefulWidget {
  final FuenteOps fuente;
  final Fila? inicial; // edición o copia
  final bool copiar;
  final bool servicio; // servicio a cliente: solo la solicitud, sin asignar (STX)
  final String? area; // americano | nacional (si no, el del movimiento o americano)
  final String? ordenId; // tramo nuevo de una orden de servicio
  final String? tipoInicial;
  const MovimientoOpsScreen(
      {super.key,
      this.fuente = const FuenteOps(),
      this.inicial,
      this.copiar = false,
      this.servicio = false,
      this.area,
      this.ordenId,
      this.tipoInicial});

  @override
  State<MovimientoOpsScreen> createState() => _MovimientoOpsScreenState();
}

const mediosAutorizacion = ['Correo', 'WhatsApp', 'Teléfono', 'En persona'];

class _MovimientoOpsScreenState extends State<MovimientoOpsScreen> {
  late String _tipo;
  late String _area;
  bool _corto = false, _redondo = false, _cpLista = false;
  final _cpFolio = TextEditingController();
  final _refExterna = TextEditingController();
  final List<TextEditingController> _paradas = [];
  String _sentido = 'expo';
  String _carga = 'cargada';
  String? _lineaId;
  String? _unidadId, _operadorId, _operador2Id;
  String? _avcTipo;
  String? _avcFecha;
  String? _medio;
  late DateTime _fecha;
  TimeOfDay? _cita;
  final _caja = TextEditingController();
  final _guia = TextEditingController();
  final _cliente = TextEditingController();
  final _origen = TextEditingController();
  final _destino = TextEditingController();
  final _autorizo = TextEditingController();
  final _notas = TextEditingController();
  final _forzar = TextEditingController();

  Fila? _recursos;
  Object? _error;
  Fila? _disp;
  Timer? _espera;
  bool _guardando = false;

  FuenteOps get _f => widget.fuente;
  String? get _id => widget.copiar ? null : widget.inicial?['id'] as String?;
  bool get _esTrompo => _tipo == 'trompo';
  bool get _esB1 => _tipo == 'cruce_b1';
  bool get _nacional => _area == 'nacional';
  bool get _esViaje => _tipo == 'viaje_nacional';
  bool get _externo => esExterno(_tipo);
  String? get _ordenId => widget.ordenId ?? (widget.copiar ? null : widget.inicial?['orden_id'] as String?);

  @override
  void initState() {
    super.initState();
    final m = widget.inicial;
    final h = DateTime.now();
    _fecha = DateTime(h.year, h.month, h.day);
    _area = widget.area ?? m?['area'] as String? ?? 'americano';
    _tipo = widget.tipoInicial ?? (_nacional ? 'viaje_nacional' : 'cruce_transfer');
    if (m != null) {
      _tipo = m['tipo'] as String? ?? _tipo;
      _corto = m['corto'] == true;
      _cpLista = !widget.copiar && m['carta_porte_lista'] == true;
      if (!widget.copiar) _cpFolio.text = texto(m['carta_porte_folio']);
      _refExterna.text = widget.copiar ? '' : texto(m['ref_externa']);
      for (final pa in (m['paradas'] as List? ?? const [])) {
        _paradas.add(TextEditingController(text: texto((pa as Map)['lugar'])));
      }
      _sentido = m['sentido'] as String? ?? 'expo';
      _carga = m['carga'] as String? ?? 'cargada';
      _lineaId = m['linea_id'] as String?;
      _cliente.text = texto(m['cliente']);
      _origen.text = texto(m['origen']);
      _destino.text = texto(m['destino']);
      _avcTipo = m['avc_tipo'] as String?;
      _autorizo.text = texto(m['autorizo']);
      _medio = m['autorizo_medio'] as String?;
      if (!widget.copiar) {
        // En una copia cambian la caja, la referencia y la asignación
        _caja.text = texto(m['caja']);
        _guia.text = texto(m['guia']);
        _unidadId = m['unidad_id'] as String?;
        _operadorId = m['operador_id'] as String?;
        _operador2Id = m['operador2_id'] as String?;
        _avcFecha = m['avc_fecha'] as String?;
        _notas.text = texto(m['notas']);
        _fecha = DateTime.tryParse(texto(m['fecha'])) ?? _fecha;
        final c = texto(m['hora_cita']);
        if (c.length >= 5) _cita = TimeOfDay(hour: int.parse(c.substring(0, 2)), minute: int.parse(c.substring(3, 5)));
      } else if (widget.ordenId != null) {
        // Tramo nuevo de una orden: misma caja y referencia
        _caja.text = texto(m['caja']);
        _guia.text = texto(m['guia']);
      }
    }
    _cargarRecursos();
  }

  @override
  void dispose() {
    _espera?.cancel();
    for (final c in [_caja, _guia, _cliente, _origen, _destino, _autorizo, _notas, _forzar, _cpFolio, _refExterna, ..._paradas]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _cargarRecursos() async {
    try {
      final r = await _f.recursos(_fecha, _area);
      if (!mounted) return;
      setState(() {
        _recursos = r;
        if (widget.servicio && !_externo) _lineaId = r['linea_stx'] as String? ?? _lineaId;
        _error = null;
      });
      _revisar();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Fila> _de(String k) => [for (final x in (_recursos?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Fila? _buscarEn(String k, String? id) => id == null ? null : _de(k).where((x) => x['id'] == id).firstOrNull;

  Fila _datos() => {
        if (_id != null) 'id': _id,
        'tipo': _tipo,
        'area': _area,
        if (_ordenId != null) 'orden_id': _ordenId,
        if (_esViaje) ...{
          'corto': _corto,
          if (_id == null) 'redondo': _redondo,
          'carta_porte_folio': _cpFolio.text.trim(),
          'carta_porte_lista': _cpLista,
          'paradas': [
            for (final c in _paradas)
              if (c.text.trim().isNotEmpty) {'lugar': c.text.trim()}
          ],
        },
        'ref_externa': _refExterna.text.trim(),
        'sentido': _esTrompo ? null : _sentido,
        'carga': _esTrompo ? 'trompo' : _carga,
        'linea_id': _lineaId,
        'cliente': _cliente.text.trim(),
        'caja': _esTrompo ? '' : _caja.text.trim(),
        'guia': _guia.text.trim(),
        'origen': _origen.text.trim(),
        'destino': _destino.text.trim(),
        'unidad_id': _externo ? null : _unidadId,
        'operador_id': _externo ? null : _operadorId,
        'operador2_id': _esB1 ? _operador2Id : null,
        'fecha': fechaIso(_fecha),
        'hora_cita': _cita == null ? null : '${_cita!.hour.toString().padLeft(2, '0')}:${_cita!.minute.toString().padLeft(2, '0')}',
        'avc_tipo': _nacional ? null : _avcTipo,
        'avc_fecha': _nacional || _avcTipo == null ? null : _avcFecha,
        'autorizo': _autorizo.text.trim(),
        'autorizo_medio': _medio,
        'notas': _notas.text.trim(),
        if (_forzar.text.trim().isNotEmpty) 'forzar_motivo': _forzar.text.trim(),
      };

  /// Revisa la disponibilidad poco después del último cambio.
  void _revisar() {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 400), () async {
      final p = _datos();
      if (p['unidad_id'] == null && p['operador_id'] == null && p['operador2_id'] == null) {
        if (mounted) setState(() => _disp = null);
        return;
      }
      // La caja aún no existe como id: el servidor la revisa al guardar.
      try {
        final d = await _f.disponibilidad({...p, 'caja_id': _cajaIdConocida()});
        if (mounted) setState(() => _disp = d);
      } catch (_) {}
    });
  }

  String? _cajaIdConocida() {
    final m = widget.inicial;
    if (m == null || widget.copiar) return null;
    return texto(m['caja']).toUpperCase() == _caja.text.trim().toUpperCase() ? m['caja_id'] as String? : null;
  }

  List<String> get _bloqueos => [for (final x in (_disp?['bloqueos'] as List? ?? const [])) '$x'];
  List<String> get _avisos => [for (final x in (_disp?['avisos'] as List? ?? const [])) '$x'];

  Future<void> _guardar() async {
    if (!_esTrompo && _caja.text.trim().isEmpty) {
      avisar(context, _externo ? 'Escribe la caja' : 'Escribe la caja (o elige Trompo)');
      return;
    }
    setState(() => _guardando = true);
    try {
      final r = await _f.guardar(_datos());
      if (!mounted) return;
      final avisos = [for (final x in (r['avisos'] as List? ?? const [])) '$x'];
      avisar(context, '${r['folio']} guardado${avisos.isEmpty ? '' : ' · revisa: ${avisos.join('; ')}'}');
      Navigator.pop(context, r['id']);
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _elegir({
    required String titulo,
    required String clave,
    required String? actual,
    required ValueChanged<String?> alElegir,
    required String Function(Fila) nombre,
    required String Function(Fila) detalle,
  }) async {
    final r = await showModalBottomSheet<(String?,)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _Selector(titulo: titulo, opciones: _de(clave), actual: actual, nombre: nombre, detalle: detalle),
    );
    if (r != null) {
      alElegir(r.$1);
      _revisar();
    }
  }

  String _detalleOperador(Fila o) {
    final rev = o['revision'] as Map? ?? const {};
    final b = (rev['bloqueos'] as List? ?? const []);
    return [
      if (o['linea'] != null) '${o['linea']}',
      if (o['jornada'] != null) estadosJornada[o['jornada']] ?? '${o['jornada']}',
      if ((o['movimientos'] as num? ?? 0) > 0) '${o['movimientos']} mov. ese día',
      if (b.isNotEmpty) b.join('; '),
    ].join(' · ');
  }

  String _detalleUnidad(Fila u) {
    final rev = u['revision'] as Map? ?? const {};
    final b = (rev['bloqueos'] as List? ?? const []);
    return [
      if (u['linea'] != null) '${u['linea']}',
      if (u['operador_asignado'] != null) 'Opera ${u['operador_asignado']}',
      if (u['ubicacion'] == 'fuera') 'Fuera del patio',
      if ((u['movimientos'] as num? ?? 0) > 0) '${u['movimientos']} mov. ese día',
      if (b.isNotEmpty) b.join('; '),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final titulo = _id != null
        ? 'Editar ${widget.inicial?['folio'] ?? ''}'
        : (widget.copiar
            ? 'Copia de movimiento'
            : (_ordenId != null ? 'Nuevo tramo' : (widget.servicio ? 'Nueva solicitud' : 'Nuevo movimiento')));
    return Scaffold(
      appBar: AppBar(title: Text(titulo)),
      body: _recursos == null
          ? (_error != null
              ? EstadoCarga(snap: AsyncSnapshot.withError(ConnectionState.done, _error!), reintentar: _cargarRecursos)
              : const Center(child: CircularProgressIndicator()))
          : Angosto(
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: _campos()),
            ),
      bottomNavigationBar: _recursos == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  onPressed: _guardando ? null : _guardar,
                  icon: _guardando
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.save_outlined),
                  label: Text(_bloqueos.isNotEmpty && _forzar.text.trim().isNotEmpty ? 'Guardar (forzado)' : 'Guardar'),
                ),
              ),
            ),
    );
  }

  List<Widget> _campos() {
    final lugares = [for (final l in _de('lugares')) if (l['activo'] != false) '${l['nombre']}'];
    final clientes = [for (final c in (_recursos?['clientes'] as List? ?? const [])) '$c'];
    final unidad = _buscarEn('unidades', _unidadId);
    final op1 = _buscarEn('operadores', _operadorId);
    final op2 = _buscarEn('operadores', _operador2Id);
    final superviso = _recursos?['superviso'] == true;
    final tipos = _nacional
        ? const ['viaje_nacional', 'recepcion_externo', 'entrega_externo', 'trompo']
        : (widget.servicio ? const ['cruce_transfer', 'colocacion', 'trompo'] : tiposAmericano);
    return [
      // Servicio a cliente y tramos de una orden eligen el área; despacho usa la de su tablero
      if ((widget.servicio || _ordenId != null) && _id == null) ...[
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'americano', label: Text('Internacional'), icon: Icon(Icons.swap_horiz)),
            ButtonSegment(value: 'nacional', label: Text('Nacional'), icon: Icon(Icons.route)),
          ],
          selected: {_area},
          onSelectionChanged: (s) {
            setState(() {
              _area = s.first;
              _tipo = _nacional ? 'viaje_nacional' : 'cruce_transfer';
            });
            _cargarRecursos();
          },
        ),
        const SizedBox(height: 12),
      ],
      Text('Tipo', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in tipos)
          ChoiceChip(
            avatar: Icon(iconoTipo(t), size: 18),
            label: Text(tiposMovimiento[t]!),
            selected: _tipo == t,
            onSelected: (_) {
              setState(() {
                _tipo = t;
                if (widget.servicio && !_externo) _lineaId = _recursos?['linea_stx'] as String? ?? _lineaId;
              });
              _revisar();
            },
          ),
      ]),
      if (_externo) ...[
        const SizedBox(height: 6),
        Text(
          _tipo == 'recepcion_externo'
              ? 'El transfer externo deja la caja en STX. Se marca sola cuando caseta registra la entrada de la caja.'
              : 'El transfer externo se lleva la caja de STX. Se marca sola cuando caseta registra la salida de la caja.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      const SizedBox(height: 12),
      if (!_esTrompo)
        Wrap(spacing: 16, runSpacing: 8, children: [
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'expo', label: Text('Expo')), ButtonSegment(value: 'impo', label: Text('Impo'))],
            selected: {_sentido},
            onSelectionChanged: (s) => setState(() => _sentido = s.first),
          ),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'cargada', label: Text('Cargada')),
              ButtonSegment(value: 'vacia', label: Text('Vacía'))
            ],
            selected: {_carga == 'trompo' ? 'cargada' : _carga},
            onSelectionChanged: (s) => setState(() => _carga = s.first),
          ),
        ]),
      const SizedBox(height: 12),
      DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: _lineaId,
        decoration: InputDecoration(labelText: _externo ? 'Transfer externo (línea)' : 'Línea'),
        items: [
          const DropdownMenuItem(value: null, child: Text('Sin línea')),
          for (final l in _de('lineas')) DropdownMenuItem(value: '${l['id']}', child: Text('${l['nombre']}')),
        ],
        onChanged: widget.servicio && !_externo ? null : (v) => setState(() => _lineaId = v),
      ),
      const SizedBox(height: 8),
      _Sugerencias(controlador: _cliente, etiqueta: 'Cliente', opciones: clientes),
      if (!_esTrompo) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _caja,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Caja *'),
              onChanged: (_) => _revisar(),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _guia,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Guía / referencia'),
            ),
          ),
        ]),
      ],
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: _Sugerencias(controlador: _origen, etiqueta: 'Origen', opciones: lugares, mayusculas: true)),
        const SizedBox(width: 12),
        Expanded(child: _Sugerencias(controlador: _destino, etiqueta: 'Destino', opciones: lugares, mayusculas: true)),
      ]),
      if (_esViaje) ...[
        const SizedBox(height: 8),
        Text('Paradas (bodegas en orden, antes del destino)', style: Theme.of(context).textTheme.bodySmall),
        for (var i = 0; i < _paradas.length; i++)
          Row(children: [
            Expanded(
              child: _Sugerencias(
                  key: ObjectKey(_paradas[i]), controlador: _paradas[i], etiqueta: 'Parada ${i + 1}', opciones: lugares, mayusculas: true),
            ),
            IconButton(
              tooltip: 'Quitar parada',
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: () => setState(() => _paradas.removeAt(i).dispose()),
            ),
          ]),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _paradas.add(TextEditingController())),
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Agregar parada'),
          ),
        ),
        Wrap(spacing: 8, runSpacing: 4, children: [
          FilterChip(
            avatar: const Icon(Icons.timelapse, size: 18),
            label: const Text('Corto (mismo día)'),
            selected: _corto,
            onSelected: (v) => setState(() => _corto = v),
          ),
          if (_id == null)
            FilterChip(
              avatar: const Icon(Icons.loop, size: 18),
              label: const Text('Redondo (crea el regreso)'),
              selected: _redondo,
              onSelected: (v) => setState(() => _redondo = v),
            ),
        ]),
      ],
      if (_nacional && !widget.servicio) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _refExterna,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Número de viaje del cliente o de TSI'),
        ),
      ],
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: CampoFecha(
            etiqueta: 'Fecha',
            valor: fechaIso(_fecha),
            alCambiar: (v) {
              if (v == null) return;
              setState(() => _fecha = DateTime.parse(v));
              _cargarRecursos();
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            onTap: () async {
              final t = await showTimePicker(context: context, initialTime: _cita ?? TimeOfDay.now());
              if (t != null) setState(() => _cita = t);
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: 'Hora de cita',
                suffixIcon: _cita == null
                    ? const Icon(Icons.schedule)
                    : IconButton(icon: const Icon(Icons.clear), tooltip: 'Quitar hora', onPressed: () => setState(() => _cita = null)),
              ),
              child: Text(_cita == null ? 'Sin hora' : _cita!.format(context)),
            ),
          ),
        ),
      ]),
      if (widget.servicio) ...[
        const SizedBox(height: 12),
        Text('Despacho asigna el tracto y el operador y lleva los estatus.', style: Theme.of(context).textTheme.bodySmall),
      ],
      if (!widget.servicio && !_externo) ...[
      const SizedBox(height: 16),
      Text('Asignación', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      _Campo(
        icono: Icons.local_shipping_outlined,
        etiqueta: 'Tracto',
        valor: unidad == null ? null : '${unidad['numero']}',
        detalle: unidad == null ? null : _detalleUnidad(unidad),
        alTocar: () => _elegir(
          titulo: 'Tracto',
          clave: 'unidades',
          actual: _unidadId,
          nombre: (u) => '${u['numero']}',
          detalle: _detalleUnidad,
          alElegir: (v) => setState(() {
            _unidadId = v;
            // Si el tracto tiene operador fijo y no hay operador, se propone
            final u = _buscarEn('unidades', v);
            if (_operadorId == null && u?['operador_asignado_id'] != null &&
                _buscarEn('operadores', '${u!['operador_asignado_id']}') != null) {
              _operadorId = '${u['operador_asignado_id']}';
            }
          }),
        ),
        alQuitar: _unidadId == null ? null : () => setState(() => _unidadId = null),
      ),
      _Campo(
        icono: Icons.person_outline,
        etiqueta: _esB1 ? 'Operador 1' : 'Operador',
        valor: op1?['nombre'] as String?,
        detalle: op1 == null ? null : _detalleOperador(op1),
        alTocar: () => _elegir(
          titulo: 'Operador',
          clave: 'operadores',
          actual: _operadorId,
          nombre: (o) => '${o['nombre']}',
          detalle: _detalleOperador,
          alElegir: (v) => setState(() => _operadorId = v),
        ),
        alQuitar: _operadorId == null ? null : () => setState(() => _operadorId = null),
      ),
      if (_esB1)
        _Campo(
          icono: Icons.group_outlined,
          etiqueta: 'Operador 2 (team)',
          valor: op2?['nombre'] as String?,
          detalle: op2 == null ? null : _detalleOperador(op2),
          alTocar: () => _elegir(
            titulo: 'Operador 2',
            clave: 'operadores',
            actual: _operador2Id,
            nombre: (o) => '${o['nombre']}',
            detalle: _detalleOperador,
            alElegir: (v) => setState(() => _operador2Id = v),
          ),
          alQuitar: _operador2Id == null ? null : () => setState(() => _operador2Id = null),
        ),
      if (_bloqueos.isNotEmpty || _avisos.isNotEmpty) ...[
        const SizedBox(height: 8),
        _Disponibilidad(bloqueos: _bloqueos, avisos: _avisos),
        if (_bloqueos.isNotEmpty && superviso) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _forzar,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Motivo para asignar de todos modos',
              helperText: 'Queda registrado con tu nombre',
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
      ],
      ],
      if (_esViaje && !widget.servicio) ...[
        const SizedBox(height: 16),
        Text('Carta porte', style: Theme.of(context).textTheme.titleSmall),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _cpFolio,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Folio de carta porte'),
            ),
          ),
          const SizedBox(width: 12),
          FilterChip(
            label: const Text('Lista'),
            selected: _cpLista,
            onSelected: (v) {
              setState(() => _cpLista = v);
              _revisar();
            },
          ),
        ]),
      ],
      if (!_esTrompo && !_nacional) ...[
        const SizedBox(height: 16),
        Text('AVC', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<String?>(
              isExpanded: true,
              initialValue: _avcTipo,
              decoration: const InputDecoration(labelText: 'Tipo de pedimento'),
              items: const [
                DropdownMenuItem(value: null, child: Text('Sin AVC')),
                DropdownMenuItem(value: 'normal', child: Text('Normal (3 días)')),
                DropdownMenuItem(value: 'remesa', child: Text('Remesa o consolidado')),
              ],
              onChanged: (v) => setState(() {
                _avcTipo = v;
                _avcFecha ??= fechaIso(DateTime.now());
              }),
            ),
          ),
          const SizedBox(width: 12),
          if (_avcTipo != null)
            Expanded(child: CampoFecha(etiqueta: 'Fecha del AVC', valor: _avcFecha, alCambiar: (v) => setState(() => _avcFecha = v))),
        ]),
      ],
      if (!widget.servicio && !_externo) ...[
      const SizedBox(height: 16),
      Text('Autorización', style: Theme.of(context).textTheme.titleSmall),
      Text(
        _esB1
            ? 'En B1 la lista por correo ya es la autorización.'
            : 'Solo hace falta si la unidad o la caja va en mal estado (autoriza el supervisor de Millennial del área).',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _autorizo,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Autorizó'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DropdownButtonFormField<String?>(
            isExpanded: true,
            initialValue: _medio,
            decoration: const InputDecoration(labelText: 'Medio'),
            items: [
              const DropdownMenuItem(value: null, child: Text('—')),
              for (final m in mediosAutorizacion) DropdownMenuItem(value: m, child: Text(m)),
            ],
            onChanged: (v) => setState(() => _medio = v),
          ),
        ),
      ]),
      ],
      const SizedBox(height: 8),
      TextField(
        controller: _notas,
        maxLines: 2,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Notas'),
      ),
    ];
  }
}

/// Bloqueos (no se puede) y avisos (revisar) de la asignación.
class _Disponibilidad extends StatelessWidget {
  final List<String> bloqueos;
  final List<String> avisos;
  const _Disponibilidad({required this.bloqueos, required this.avisos});

  @override
  Widget build(BuildContext context) {
    final rojo = const Color(0xFFC62828), naranja = const Color(0xFFEF6C00);
    Widget linea(String t, IconData i, Color c) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 18, color: c),
            const SizedBox(width: 6),
            Expanded(child: Text(t)),
          ]),
        );
    final c = bloqueos.isNotEmpty ? rojo : naranja;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withValues(alpha: 0.4)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (bloqueos.isNotEmpty)
          Text('No se puede asignar', style: TextStyle(fontWeight: FontWeight.w700, color: rojo)),
        for (final b in bloqueos) linea(b, Icons.block, rojo),
        for (final a in avisos) linea(a, Icons.warning_amber_rounded, naranja),
      ]),
    );
  }
}

class _Campo extends StatelessWidget {
  final IconData icono;
  final String etiqueta;
  final String? valor;
  final String? detalle;
  final VoidCallback alTocar;
  final VoidCallback? alQuitar;
  const _Campo({
    required this.icono,
    required this.etiqueta,
    required this.valor,
    required this.detalle,
    required this.alTocar,
    this.alQuitar,
  });

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icono),
        title: Text(valor ?? 'Elegir ${etiqueta.toLowerCase()}',
            style: valor == null ? TextStyle(color: Theme.of(context).colorScheme.primary) : null),
        subtitle: Text(valor == null ? etiqueta : [etiqueta, if (detalle != null && detalle!.isNotEmpty) detalle!].join(' · '),
            maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: alQuitar == null ? const Icon(Icons.chevron_right) : IconButton(tooltip: 'Quitar', icon: const Icon(Icons.clear), onPressed: alQuitar),
        onTap: alTocar,
      );
}

/// Lista para elegir con búsqueda; los que tienen bloqueos van al final, en rojo.
class _Selector extends StatefulWidget {
  final String titulo;
  final List<Fila> opciones;
  final String? actual;
  final String Function(Fila) nombre;
  final String Function(Fila) detalle;
  const _Selector({required this.titulo, required this.opciones, required this.actual, required this.nombre, required this.detalle});

  @override
  State<_Selector> createState() => _SelectorState();
}

class _SelectorState extends State<_Selector> {
  String _q = '';

  bool _bloqueado(Fila x) => ((x['revision'] as Map?)?['bloqueos'] as List? ?? const []).isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toUpperCase();
    final lista = [
      for (final x in widget.opciones)
        if (q.isEmpty || widget.nombre(x).toUpperCase().contains(q) || texto(x['linea']).toUpperCase().contains(q)) x
    ]..sort((a, b) {
        final c = (_bloqueado(a) ? 1 : 0).compareTo(_bloqueado(b) ? 1 : 0);
        return c != 0 ? c : widget.nombre(a).compareTo(widget.nombre(b));
      });
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            autofocus: true,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Buscar ${widget.titulo.toLowerCase()}'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: ListView(children: [
            for (final x in lista)
              ListTile(
                selected: x['id'] == widget.actual,
                leading: Icon(_bloqueado(x) ? Icons.block : Icons.check_circle_outline,
                    color: _bloqueado(x) ? const Color(0xFFC62828) : const Color(0xFF2E7D32)),
                title: Text(widget.nombre(x)),
                subtitle: Text(widget.detalle(x), maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(context, (x['id'] as String?,)),
              ),
            if (lista.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin resultados'))),
          ]),
        ),
      ]),
    );
  }
}

/// Campo de texto libre con sugerencias.
class _Sugerencias extends StatefulWidget {
  final TextEditingController controlador;
  final String etiqueta;
  final List<String> opciones;
  final bool mayusculas;
  const _Sugerencias({super.key, required this.controlador, required this.etiqueta, required this.opciones, this.mayusculas = false});

  @override
  State<_Sugerencias> createState() => _SugerenciasState();
}

class _SugerenciasState extends State<_Sugerencias> {
  final _foco = FocusNode();

  @override
  void dispose() {
    _foco.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawAutocomplete<String>(
        textEditingController: widget.controlador,
        focusNode: _foco,
        optionsBuilder: (v) {
          final q = v.text.trim().toUpperCase();
          if (q.isEmpty) return const Iterable<String>.empty();
          return widget.opciones.where((o) => o.toUpperCase().contains(q) && o.toUpperCase() != q).take(8);
        },
        fieldViewBuilder: (context, c, foco, alEnviar) => TextField(
          controller: c,
          focusNode: foco,
          textCapitalization: widget.mayusculas ? TextCapitalization.characters : TextCapitalization.words,
          decoration: InputDecoration(labelText: widget.etiqueta),
        ),
        optionsViewBuilder: (context, alElegir, opciones) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240, maxWidth: 320),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [for (final o in opciones) ListTile(dense: true, title: Text(o), onTap: () => alElegir(o))],
              ),
            ),
          ),
        ),
      );
}
