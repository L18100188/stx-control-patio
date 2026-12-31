import 'dart:async';

import 'package:flutter/material.dart';

import '../data/repositorio.dart' show mensajeDeError;
import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila, fechaIso;
import 'clientes_screen.dart' show preguntarAltaCliente, resumenPlantilla;
import 'datos_ops.dart';
import 'tarifas_screen.dart' show tarifaPara, tarifaSinLugar, textoTarifa;
import 'lugares_screen.dart' show elegirEstado, tiposLugar, ubicacionLugar;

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
  final bool elegirArea; // alta desde Servicios armados: elige internacional o nacional
  final bool areaFija; // tramo de un servicio armado: el tipo ya viene decidido por la secuencia
  const MovimientoOpsScreen(
      {super.key,
      this.fuente = const FuenteOps(),
      this.inicial,
      this.copiar = false,
      this.servicio = false,
      this.area,
      this.ordenId,
      this.tipoInicial,
      this.elegirArea = false,
      this.areaFija = false});

  @override
  State<MovimientoOpsScreen> createState() => _MovimientoOpsScreenState();
}

const mediosAutorizacion = ['Correo', 'WhatsApp', 'Teléfono', 'En persona'];

/// Un tramo del formulario: ruta, fecha y asignación. El principal es el
/// movimiento que se captura; los extra son las secciones de servicio
/// completo (nacional) y regreso.
class _Tramo {
  String area;
  String tipo;
  String? origen, destino;
  final List<String?> paradas = [];
  DateTime fecha;
  TimeOfDay? cita;
  String? unidadId, operadorId, operador2Id;
  String carga;
  bool corto = false, cpLista = false;
  final cpFolio = TextEditingController();
  final forzar = TextEditingController();
  Fila? disp;
  Timer? espera;
  _Tramo({required this.area, required this.tipo, required this.fecha, this.origen, this.destino, this.carga = 'cargada'});

  bool get esViaje => tipo == 'viaje_nacional';
  bool get esB1 => tipo == 'cruce_b1';
  List<String> get bloqueos => [for (final x in (disp?['bloqueos'] as List? ?? const [])) '$x'];
  List<String> get avisos => [for (final x in (disp?['avisos'] as List? ?? const [])) '$x'];
  String? get hora => cita == null ? null : '${cita!.hour.toString().padLeft(2, '0')}:${cita!.minute.toString().padLeft(2, '0')}';

  Fila datos() => {
        'tipo': tipo,
        'area': area,
        'origen': origen ?? '',
        'destino': destino ?? '',
        'fecha': fechaIso(fecha),
        'hora_cita': hora,
        'unidad_id': unidadId,
        'operador_id': operadorId,
        'operador2_id': esB1 ? operador2Id : null,
        if (esViaje) ...{
          'corto': corto,
          'carta_porte_folio': cpFolio.text.trim(),
          'carta_porte_lista': cpLista,
          'paradas': [
            for (final x in paradas)
              if (x != null && x.isNotEmpty) {'lugar': x}
          ],
        },
        if (forzar.text.trim().isNotEmpty) 'forzar_motivo': forzar.text.trim(),
      };

  void dispose() {
    espera?.cancel();
    cpFolio.dispose();
    forzar.dispose();
  }
}

class _MovimientoOpsScreenState extends State<MovimientoOpsScreen> {
  late final _Tramo _t; // tramo principal
  _Tramo? _otro; // servicio completo: la sección de la otra área (nacional si el principal es cruce, cruce si es nacional)
  _Tramo? _reg; // regreso del viaje nacional
  String? _ext; // transfer externo: deja (impo) | lleva (expo)
  String? _extLinea;
  final _refExterna = TextEditingController();
  String _sentido = 'expo';
  String? _lineaId;
  String? _avcTipo;
  String? _avcFecha;
  String? _medio;
  final _caja = TextEditingController();
  bool _avisarCaja = false; // notificar cuando la caja entre a STX por caseta
  final _guia = TextEditingController();
  final _cliente = TextEditingController();
  final _autorizo = TextEditingController();
  final _notas = TextEditingController();

  final Map<String, Fila> _rec = {};
  // Servicio a cliente: catálogo, tarifas, plantillas y precio
  List<Fila> _catClientes = const [];
  List<Fila> _catTarifas = const [];
  List<Fila> _catPlantillas = const [];
  final _precio = TextEditingController();
  String _moneda = 'USD';
  // Equipo de amarre (lo pide servicio a cliente): {'bandas': 2, 'gatas': 1}
  final Map<String, int> _amarre = {};
  Object? _error;
  bool _guardando = false;

  FuenteOps get _f => widget.fuente;
  String? get _id => widget.copiar ? null : widget.inicial?['id'] as String?;
  String get _tipo => _t.tipo;
  String get _area => _t.area;
  bool get _esTrompo => _tipo == 'trompo';
  bool get _nacional => _area == 'nacional';
  bool get _esViaje => _tipo == 'viaje_nacional';
  bool get _externo => esExterno(_tipo);
  bool get _esCruce => _tipo == 'cruce_transfer' || _tipo == 'cruce_b1';
  /// Tramo de cruce del formulario (el principal o la sección de servicio completo).
  _Tramo? get _cruceT => _esCruce ? _t : (_otro != null && !_otro!.esViaje ? _otro : null);
  bool get _conAvc => _cruceT != null; // colocación, trompo y nacional no llevan AVC
  String? get _ordenId => widget.ordenId ?? (widget.copiar ? null : widget.inicial?['orden_id'] as String?);
  /// Las secciones extra solo se arman en un alta suelta (no en edición ni en tramos de una orden).
  bool get _armable => _id == null && _ordenId == null && !_soloDespacho;
  /// Despachador sin permiso para crear servicios STX: en un alta solo trompos y
  /// cruces de otras líneas (Millennial, Jigsaw); lo demás lo crea servicio a cliente.
  bool get _soloDespacho => !FuenteOps.comercial && !widget.servicio && _id == null && _ordenId == null;
  /// Líneas "excepción" de caseta (Millennial, Jigsaw…): las únicas en las que despacho crea cruces.
  bool _esExcepcion(String? id) => id != null && _de('lineas').any((l) => '${l['id']}' == id && l['grupo'] == 'excepcion');
  /// Despacho abre un servicio que no creó (STX): solo completa caja, tracto, operadores,
  /// carta porte, AVC y notas; lo demás lo cambia servicio a cliente o el supervisor.
  bool get _soloCompleta {
    if (FuenteOps.comercial || widget.servicio || _id == null) return false;
    final m = widget.inicial!;
    final tipo = '${m['tipo']}';
    final linea = m['linea_id'] as String?;
    if (tipo == 'trompo') return false;
    if ((tipo == 'cruce_transfer' || tipo == 'cruce_b1') && _esExcepcion(linea)) return false;
    return true;
  }
  /// Servicio a cliente y supervisor capturan la referencia del cliente al crear.
  bool get _pideRef => (FuenteOps.comercial || widget.servicio) && _id == null && !_esTrompo && !_externo;
  Fila? get _recursos => _rec[_area];
  List<_Tramo> get _tramos => [_t, ?_otro, ?_reg];

  @override
  void initState() {
    super.initState();
    final m = widget.inicial;
    final h = DateTime.now();
    final area = widget.area ?? m?['area'] as String? ?? 'americano';
    _t = _Tramo(
        area: area,
        tipo: widget.tipoInicial ??
            (area == 'nacional'
                ? (m == null && widget.ordenId == null && !FuenteOps.comercial && !widget.servicio ? 'trompo' : 'viaje_nacional')
                : 'cruce_transfer'),
        fecha: DateTime(h.year, h.month, h.day));
    if (m != null) {
      _t.tipo = m['tipo'] as String? ?? _t.tipo;
      _t.corto = m['corto'] == true;
      _t.cpLista = !widget.copiar && m['carta_porte_lista'] == true;
      if (!widget.copiar) _t.cpFolio.text = texto(m['carta_porte_folio']);
      _refExterna.text = widget.copiar ? '' : texto(m['ref_externa']);
      for (final pa in (m['paradas'] as List? ?? const [])) {
        _t.paradas.add(texto((pa as Map)['lugar']));
      }
      _sentido = m['sentido'] as String? ?? 'expo';
      _t.carga = m['carga'] as String? ?? 'cargada';
      _lineaId = m['linea_id'] as String?;
      _cliente.text = texto(m['cliente']);
      if (!widget.copiar && m['precio'] != null) _precio.text = '${m['precio']}';
      if (m['amarre'] is Map) {
        (m['amarre'] as Map).forEach((k, v) {
          if (v is num && v > 0) _amarre['$k'] = v.toInt();
        });
      }
      _moneda = m['moneda'] as String? ?? 'USD';
      _t.origen = _nulo(texto(m['origen']));
      _t.destino = _nulo(texto(m['destino']));
      _avcTipo = m['avc_tipo'] as String?;
      _autorizo.text = texto(m['autorizo']);
      _medio = m['autorizo_medio'] as String?;
      if (!widget.copiar) {
        // En una copia cambian la caja, la referencia y la asignación
        _caja.text = texto(m['caja']);
        _avisarCaja = m['avisar_caja'] == true;
        _guia.text = texto(m['guia']);
        _t.unidadId = m['unidad_id'] as String?;
        _t.operadorId = m['operador_id'] as String?;
        _t.operador2Id = m['operador2_id'] as String?;
        _avcFecha = m['avc_fecha'] as String?;
        _notas.text = texto(m['notas']);
        _t.fecha = DateTime.tryParse(texto(m['fecha'])) ?? _t.fecha;
        final c = texto(m['hora_cita']);
        if (c.length >= 5) _t.cita = TimeOfDay(hour: int.parse(c.substring(0, 2)), minute: int.parse(c.substring(3, 5)));
      } else if (widget.ordenId != null) {
        // Tramo nuevo de una orden: misma caja y referencia
        _caja.text = texto(m['caja']);
        _guia.text = texto(m['guia']);
      }
    }
    _cargarRecursos();
  }

  static String? _nulo(String s) => s.isEmpty ? null : s;

  @override
  void dispose() {
    for (final t in _tramos) {
      t.dispose();
    }
    for (final c in [_caja, _guia, _cliente, _autorizo, _notas, _refExterna, _precio]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Carga los recursos de cada área que usa el formulario (tractos y operadores de esa área).
  Future<void> _cargarRecursos() async {
    try {
      final areas = {for (final t in _tramos) t.area};
      for (final a in areas) {
        _rec[a] = await _f.recursos(_t.fecha, a);
      }
      if (_catClientes.isEmpty) await _cargarCatalogo();
      if (!mounted) return;
      setState(() {
        if (widget.servicio && !_externo) _lineaId = _recursos?['linea_stx'] as String? ?? _lineaId;
        _extLinea ??= _de('lineas').where((l) => texto(l['nombre']).toUpperCase() == 'MILLENNIAL').firstOrNull?['id'] as String?;
        _error = null;
      });
      for (final t in _tramos) {
        _revisar(t);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// Clientes, tarifas y plantillas (si el usuario no los ve, el formulario sigue sin ellos).
  Future<void> _cargarCatalogo() async {
    // Cada catálogo por separado: si uno falla, los demás sí se cargan
    try {
      _catClientes = [for (final c in await _f.clientes()) if (c['activo'] != false) c];
    } catch (_) {}
    try {
      _catTarifas = await _f.tarifas();
    } catch (_) {}
    try {
      _catPlantillas = await _f.plantillas();
    } catch (_) {}
  }

  Fila? get _clienteCat {
    final n = _cliente.text.trim().toUpperCase();
    return n.isEmpty ? null : _catClientes.where((c) => '${c['nombre']}'.toUpperCase() == n).firstOrNull;
  }

  bool get _ponePrecio => FuenteOps.comercial;

  /// Precio sugerido por la tarifa del cliente: carrier, más el cruce si el servicio cruza.
  (num, String, String)? get _sugerido {
    final c = _clienteCat;
    if (c == null) return null;
    final tarifas = [for (final t in _catTarifas) if (t['cliente_id'] == c['id']) t];
    final viaje = _t.esViaje ? _t : (_otro?.esViaje == true ? _otro! : _t);
    final t = tarifaPara(tarifas, viaje.origen, viaje.destino) ??
        (_otro != null ? tarifaPara(tarifas, _t.origen ?? _otro!.origen, _otro!.destino ?? _t.destino) : null);
    if (t == null) return null;
    final cruza = _cruceT != null;
    final flete = (t['flete'] as num?) ?? 0;
    final cruce = cruza ? (t['cruce'] as num?) ?? 0 : 0;
    final detalle = cruza && cruce > 0 ? 'Carrier ${dinero(flete)} + cruce ${dinero(cruce)}' : 'Carrier ${dinero(flete)}';
    return (flete + cruce, '${t['moneda'] ?? 'USD'}', detalle);
  }

  // --- Plantillas
  Fila _datosPlantilla() => {
        'tipo': _t.tipo,
        'area': _t.area,
        'sentido': _sentido,
        'carga': _t.carga,
        'origen': _t.origen,
        'destino': _t.destino,
        'paradas': [for (final x in _t.paradas) if (x != null && x.isNotEmpty) x],
        'linea_id': _lineaId,
        'cliente': _cliente.text.trim(),
        'notas': _notas.text.trim(),
        if (_amarre.isNotEmpty) 'amarre': Map.of(_amarre),
        'servicio_completo': _otro != null,
        if (_otro != null) ...{'otro_origen': _otro!.origen, 'otro_destino': _otro!.destino},
        'redondo': _reg != null,
        'ext': _ext,
        'ext_linea': _extLinea,
      };

  Future<void> _guardarPlantilla() async {
    final c = _clienteCat;
    final nombre = await pedirMotivo(context, 'Guardar como plantilla',
        ayuda: c == null ? 'Nombre (para todos los clientes)' : 'Nombre (de ${c['nombre']})');
    if (nombre == null || !mounted) return;
    if (await intentar(context,
        () => _f.guardarPlantilla({'cliente_id': c?['id'], 'nombre': nombre, 'datos': _datosPlantilla()}),
        exito: 'Plantilla guardada')) {
      _catPlantillas = await _f.plantillas().catchError((_) => _catPlantillas);
    }
  }

  Future<void> _usarPlantilla() async {
    final c = _clienteCat;
    final lista = [
      for (final p in _catPlantillas)
        if (c == null || p['cliente_id'] == null || p['cliente_id'] == c['id']) p
    ];
    final p = await showModalBottomSheet<Fila>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.6,
        child: lista.isEmpty
            ? const Center(child: Text('Sin plantillas. Llena el formulario y usa "Guardar como plantilla".'))
            : ListView(children: [
                for (final x in lista)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text('${x['nombre']}${x['cliente'] != null ? ' · ${x['cliente']}' : ''}'),
                    subtitle: Text(resumenPlantilla(Map<String, dynamic>.from(x['datos'] as Map? ?? const {}))),
                    onTap: () => Navigator.pop(ctx, x),
                  ),
              ]),
      ),
    );
    if (p == null || !mounted) return;
    _aplicarPlantilla(Map<String, dynamic>.from(p['datos'] as Map? ?? const {}));
  }

  void _aplicarPlantilla(Fila d) {
    final area = d['area'] as String? ?? _t.area;
    if (area != _t.area && !widget.elegirArea) {
      avisar(context, 'La plantilla es de ${area == 'nacional' ? 'nacional' : 'cruces'}');
      return;
    }
    _quitarNac();
    _quitarReg();
    setState(() {
      _t.area = area;
      _t.tipo = d['tipo'] as String? ?? _t.tipo;
      _sentido = d['sentido'] as String? ?? _sentido;
      _t.carga = d['carga'] as String? ?? _t.carga;
      _t.origen = d['origen'] as String?;
      _t.destino = d['destino'] as String?;
      _amarre.clear();
      if (d['amarre'] is Map) (d['amarre'] as Map).forEach((k, v) => _amarre['$k'] = (v as num).toInt());
      _t.paradas
        ..clear()
        ..addAll([for (final x in (d['paradas'] as List? ?? const [])) '$x']);
      if (!widget.servicio || _externo) _lineaId = d['linea_id'] as String? ?? _lineaId;
      if (texto(d['cliente']).isNotEmpty) _cliente.text = texto(d['cliente']);
      if (texto(d['notas']).isNotEmpty && _notas.text.trim().isEmpty) _notas.text = texto(d['notas']);
      _ext = _esViaje ? d['ext'] as String? : null;
      _extLinea = d['ext_linea'] as String? ?? _extLinea;
    });
    if (d['servicio_completo'] == true && _armable) {
      _alternarNac(true);
      setState(() {
        _otro!.origen = d['otro_origen'] as String? ?? _otro!.origen;
        _otro!.destino = d['otro_destino'] as String? ?? _otro!.destino;
      });
    }
    if (d['redondo'] == true && _armable && _viajeBase != null) _alternarReg(true);
    _cargarRecursos();
    avisar(context, 'Plantilla aplicada: revisa caja, fecha y asignación');
  }

  List<Fila> _de(String k, [String? area]) =>
      [for (final x in (_rec[area ?? _area]?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Fila? _buscarEn(String k, String? id, [String? area]) => id == null ? null : _de(k, area).where((x) => x['id'] == id).firstOrNull;

  /// Datos comunes del movimiento (caja, línea, cliente, AVC…) más los del tramo.
  Fila _datos(_Tramo t) => {
        if (_id != null && t == _t) 'id': _id,
        if (_ordenId != null) 'orden_id': _ordenId,
        if (t == _t) 'avisar_caja': _avisarCaja && _caja.text.trim().isNotEmpty,
        if (_ordenId != null && t == _t && widget.inicial?['orden_paso'] != null) 'orden_paso': widget.inicial!['orden_paso'],
        ...t.datos(),
        'ref_externa': _refExterna.text.trim(),
        'sentido': t.tipo == 'trompo' ? null : _sentido,
        'carga': t.tipo == 'trompo' ? 'trompo' : t.carga,
        'linea_id': _lineaId,
        'cliente': _cliente.text.trim(),
        'caja': t.tipo == 'trompo' ? '' : _caja.text.trim(),
        'guia': _guia.text.trim(),
        if (esExterno(t.tipo)) ...{'unidad_id': null, 'operador_id': null},
        if (t == _cruceT || t == _t) ...{
          'avc_tipo': t == _cruceT ? _avcTipo : null,
          'avc_fecha': t == _cruceT && _avcTipo != null ? _avcFecha : null,
          'autorizo': t == _cruceT ? _autorizo.text.trim() : '',
          'autorizo_medio': t == _cruceT ? _medio : null,
        },
        if (t == _t) 'notas': _notas.text.trim(),
      };

  /// Revisa la disponibilidad del tramo poco después del último cambio.
  void _revisar([_Tramo? tramo]) {
    final t = tramo ?? _t;
    t.espera?.cancel();
    t.espera = Timer(const Duration(milliseconds: 400), () async {
      final p = _datos(t);
      if (p['unidad_id'] == null && p['operador_id'] == null && p['operador2_id'] == null) {
        if (mounted) setState(() => t.disp = null);
        return;
      }
      // La caja aún no existe como id: el servidor la revisa al guardar.
      try {
        final d = await _f.disponibilidad({...p, 'caja_id': t == _t ? _cajaIdConocida() : null});
        if (mounted) setState(() => t.disp = d);
      } catch (_) {}
    });
  }

  String? _cajaIdConocida() {
    final m = widget.inicial;
    if (m == null || widget.copiar) return null;
    return texto(m['caja']).toUpperCase() == _caja.text.trim().toUpperCase() ? m['caja_id'] as String? : null;
  }

  /// Tramos en el orden en que ocurren (para guardarlos como un servicio armado).
  /// Servicio completo: en expo primero el nacional y luego el cruce; en impo al revés.
  List<Fila> _tramosOrdenados() {
    final lista = <Fila>[];
    int? pasoViaje;
    if (_otro != null) {
      final viaje = _t.esViaje ? _t : _otro!;
      final cruce = _t.esViaje ? _otro! : _t;
      if (_sentido == 'expo') {
        lista.addAll([_datos(viaje), _datos(cruce)]);
        pasoViaje = 1;
      } else {
        lista.addAll([_datos(cruce), _datos(viaje)]);
        pasoViaje = 2;
      }
    } else {
      if (_ext == 'deja') lista.add(_datosExterno('recepcion_externo'));
      lista.add(_datos(_t));
      pasoViaje = lista.length;
      if (_ext == 'lleva') lista.add(_datosExterno('entrega_externo'));
    }
    if (_reg != null) lista.add({..._datos(_reg!), 'regreso_de_paso': pasoViaje});
    return lista;
  }

  Fila _datosExterno(String tipo) => {
        'tipo': tipo,
        'area': 'nacional',
        'linea_id': _extLinea,
        'fecha': fechaIso(_t.fecha),
        'sentido': _sentido,
        'carga': _t.carga,
        'cliente': _cliente.text.trim(),
        'guia': _guia.text.trim(),
        if (tipo == 'recepcion_externo') 'destino': _t.origen ?? '' else 'origen': _t.destino ?? '',
      };

  String? _faltante() {
    // La caja puede quedar pendiente (despacho la completa antes de avanzar de LAYOUT PENDING);
    // el transfer externo sí la necesita para marcarse solo en caseta.
    if (_externo && _caja.text.trim().isEmpty) return 'Escribe la caja';
    if (_soloDespacho && !_esTrompo && !_esExcepcion(_lineaId)) {
      return 'Elige la línea (Millennial, Jigsaw…). Los servicios de STX los crea servicio a cliente o el supervisor';
    }
    if (_pideRef && _guia.text.trim().isEmpty) return 'Escribe la guía / referencia del cliente';
    if (_pideRef && _cliente.text.trim().isEmpty) return 'Escribe el cliente';
    for (final t in _tramos) {
      if (t.operadorId != null && t.operadorId == t.operador2Id) return 'El operador 2 no puede ser el mismo que el operador 1';
    }
    for (final t in _tramos) {
      if (t.tipo != 'trompo' && (t.origen == null || t.destino == null)) {
        return 'Elige el origen y el destino${t == _t ? '' : (t == _reg ? ' del regreso' : (t.esViaje ? ' de la sección nacional' : ' del cruce'))}';
      }
    }
    if (_ext != null && _extLinea == null) return 'Elige el transfer externo';
    return null;
  }

  Future<void> _guardar() async {
    final falta = _faltante();
    if (falta != null) {
      avisar(context, falta);
      return;
    }
    if (_id == null && !await preguntarAltaCliente(context, _f, _cliente.text, _catClientes)) return;
    if (!mounted) return;
    setState(() => _guardando = true);
    try {
      final armado = _armable && (_otro != null || _reg != null || _ext != null);
      if (armado) {
        final tramos = _tramosOrdenados();
        final ida = [for (final x in tramos) if (!x.containsKey('regreso_de_paso')) x];
        final r = await _f.guardarOrden({
          'cliente': _cliente.text.trim(),
          'ref_cliente': _guia.text.trim(),
          'caja': _caja.text.trim(),
          'caja_linea_id': _ext == 'deja' ? _extLinea : _lineaId,
          'carga': _t.carga == 'trompo' ? 'cargada' : _t.carga,
          'sentido': _sentido,
          'origen': ida.first['origen'],
          'destino': ida.last['destino'],
          'instrucciones': _notas.text.trim(),
          'confirmada': true,
          'tramos': tramos,
        });
        if (!mounted) return;
        final tr = [for (final x in (r['tramos'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
        await _guardarPrecio(tr.where((x) => x['tipo'] == 'viaje_nacional').firstOrNull?['id'] ?? tr.firstOrNull?['id']);
        for (final x in tr) {
          if (!esExterno('${x['tipo']}')) await _guardarAmarre(x['id']);
        }
        if (!mounted) return;
        final n = tr.length;
        avisar(context, '${r['folio']} guardado con $n tramos');
        Navigator.pop(context, r['id']);
      } else {
        final r = await _f.guardar(_datos(_t));
        await _guardarPrecio(r['id']);
        await _guardarAmarre(r['id']);
        if (!mounted) return;
        final avisos = [for (final x in (r['avisos'] as List? ?? const [])) '$x'];
        avisar(context, '${r['folio']} guardado${avisos.isEmpty ? '' : ' · revisa: ${avisos.join('; ')}'}');
        Navigator.pop(context, r['id']);
      }
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// Equipo de amarre: solo se manda si cambió (o si es alta y lleva).
  Future<void> _guardarAmarre(Object? id) async {
    if (id == null || _esTrompo) return;
    final antes = <String, int>{};
    final a = widget.copiar ? null : widget.inicial?['amarre'];
    if (a is Map) a.forEach((k, v) => antes['$k'] = (v as num).toInt());
    final igual = antes.length == _amarre.length && _amarre.entries.every((e) => antes[e.key] == e.value);
    if (igual) return;
    try {
      await _f.guardarAmarre('$id', Map.of(_amarre));
    } catch (e) {
      if (mounted) avisar(context, 'Guardado, pero el equipo de amarre no: ${mensajeDeError(e)}');
    }
  }

  /// El precio va en el movimiento principal (en un servicio armado, en el viaje nacional).
  Future<void> _guardarPrecio(Object? id) async {
    if (!_ponePrecio || id == null) return;
    final p = leerDinero(_precio.text);
    final antes = widget.copiar ? null : widget.inicial?['precio'];
    if (p == null && antes == null) return;
    if (p == antes && _moneda == (widget.inicial?['moneda'] ?? 'USD')) return;
    try {
      await _f.precio('$id', p, _moneda);
    } catch (e) {
      if (mounted) avisar(context, 'Guardado, pero el precio no: ${mensajeDeError(e)}');
    }
  }

  Future<void> _elegir({
    required _Tramo t,
    required String titulo,
    required String clave,
    required String? actual,
    required ValueChanged<String?> alElegir,
    required String Function(Fila) nombre,
    required String Function(Fila) detalle,
    String? excluir, // el otro operador del team: no se repite
  }) async {
    final r = await showModalBottomSheet<(String?,)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _Selector(
          titulo: titulo,
          opciones: [for (final o in _de(clave, t.area)) if (excluir == null || '${o['id']}' != excluir) o],
          actual: actual,
          nombre: nombre,
          detalle: detalle),
    );
    if (r != null) {
      alElegir(r.$1);
      _revisar(t);
    }
  }

  String? _detalleLugar(String? nombre) {
    final l = nombre == null ? null : _de('lugares').where((x) => x['nombre'] == nombre).firstOrNull;
    if (l == null) return null;
    return [ubicacionLugar(l), if (texto(l['direccion']).isNotEmpty) texto(l['direccion'])].join(' · ');
  }

  /// Elige un lugar del catálogo (o lo da de alta ahí mismo).
  // --- Tarifas y últimos servicios del cliente elegido
  String? _ultimosDe;
  Future<List<Fila>>? _ultimos;
  int _vecesTarifa = 0; // cambia la llave para cerrar la lista al elegir una tarifa

  Future<List<Fila>> _cargarUltimos(String id) async {
    final c = await _f.cliente(id);
    return [for (final m in (c['ultimos'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
  }

  Widget _historialCliente() {
    final c = _clienteCat!;
    final id = '${c['id']}';
    if (_ultimosDe != id) {
      _ultimosDe = id;
      _ultimos = _cargarUltimos(id).catchError((_) => <Fila>[]);
    }
    final tarifas = [for (final t in _catTarifas) if (t['cliente_id'] == c['id'] && t['activo'] != false) t];
    final viaje = _t.esViaje ? _t : (_otro?.esViaje == true ? _otro! : _t);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: ExpansionTile(
        key: ValueKey('cliente-$id-$_vecesTarifa'),
        leading: const Icon(Icons.history),
        title: Text('Tarifas (${tarifas.length}) y últimos servicios'),
        subtitle: const Text('Toca una tarifa para llenar la ruta'),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        children: [
          if (tarifas.isEmpty)
            const ListTile(dense: true, title: Text('Sin tarifas registradas para este cliente'))
          else
            for (final t in tarifas)
              ListTile(
                dense: true,
                leading: const Icon(Icons.sell_outlined),
                title: Text(textoTarifa(t)),
                subtitle: Text([
                  if (t['flete'] != null) 'Carrier ${dinero(t['flete'] as num)}',
                  if ((t['cruce'] as num? ?? 0) > 0) 'cruce ${dinero(t['cruce'] as num)}',
                  '${t['moneda'] ?? 'USD'}',
                  if (tarifaSinLugar(t)) 'sin país, estado o ciudad: no llena la ruta',
                ].join(' · ')),
                enabled: !tarifaSinLugar(t),
                onTap: _soloCompleta || tarifaSinLugar(t)
                    ? null
                    : () {
                        setState(() {
                          viaje.origen = '${t['origen_lugar'] ?? t['origen']}';
                          viaje.destino = '${t['destino_lugar'] ?? t['destino']}';
                          _vecesTarifa++;
                        });
                        _cargarRecursos(); // un lugar nuevo de la tarifa entra al catálogo
                      },
              ),
          const Divider(),
          FutureBuilder<List<Fila>>(
            future: _ultimos,
            builder: (_, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
              }
              final l = snap.data ?? const <Fila>[];
              if (l.isEmpty) return const ListTile(dense: true, title: Text('Sin servicios anteriores'));
              return Column(children: [
                for (final m in l)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.local_shipping_outlined),
                    title: Text('${m['folio'] ?? ''} · ${rutaTexto(m)}'),
                    subtitle: Text([
                      texto(m['fecha']),
                      tiposMovimiento[m['tipo']] ?? '${m['tipo']}',
                      if (texto(m['guia']).isNotEmpty) 'Ref ${m['guia']}',
                      estadosOp[m['estado_op']] ?? '${m['estado_op']}',
                    ].join(' · ')),
                  ),
              ]);
            },
          ),
        ],
      ),
    );
  }

  /// Despacho pide un stop nuevo; servicio a cliente o el supervisor lo autoriza.
  Future<void> _solicitarStop() async {
    String? lugar;
    await _elegirLugar('Stop solicitado', null, (v) => lugar = v, lado: 'mx');
    if (lugar == null || !mounted) return;
    final nota = await pedirMotivo(context, 'Solicitar stop en $lugar',
        ayuda: 'Motivo (lo verá servicio a cliente o el supervisor)');
    if (nota == null || !mounted) return;
    await intentar(context, () => _f.solicitarStop('$_id', lugar!, nota: nota),
        exito: 'Solicitud enviada. El stop se agrega cuando lo autoricen');
  }

  /// País que corresponde al origen o destino del tramo: nacional es México → México;
  /// el cruce expo va de México a EE.UU. y el impo de EE.UU. a México. Nulo = cualquiera.
  String? _lado(_Tramo t, bool origen) {
    if (t.area == 'nacional' && (t.tipo == 'viaje_nacional' || t.tipo == 'colocacion')) return 'mx';
    if (t.tipo == 'cruce_transfer' || t.tipo == 'cruce_b1') {
      final mxPrimero = _sentido == 'expo';
      return (origen == mxPrimero) ? 'mx' : 'us';
    }
    return null;
  }

  Future<void> _elegirLugar(String titulo, String? actual, ValueChanged<String?> alElegir, {String? lado}) async {
    final r = await showModalBottomSheet<(String?,)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SelectorLugar(
        titulo: lado == null ? titulo : '$titulo (${lado == 'us' ? 'EE.UU.' : 'México'})',
        lado: lado,
        lugares: [
          for (final l in _de('lugares'))
            if (l['activo'] != false && (lado == null || l['lado'] == null || l['lado'] == lado || l['nombre'] == actual)) l
        ],
        actual: actual,
        alta: (datos) => _f.guardarLugar(datos),
      ),
    );
    if (r == null) return;
    alElegir(r.$1);
    // Un lugar nuevo: se recargan los catálogos
    if (r.$1 != null && !_de('lugares').any((l) => l['nombre'] == r.$1)) _cargarRecursos();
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
      if (u['permisionario'] == true) 'Permisionario',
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
    final bloqueado = _tramos.any((t) => t.bloqueos.isNotEmpty);
    final forzado = _tramos.any((t) => t.bloqueos.isNotEmpty && t.forzar.text.trim().isNotEmpty);
    return Scaffold(
      appBar: AppBar(title: Text(titulo), actions: [
        if (_recursos != null && _id == null && _ordenId == null)
          PopupMenuButton<String>(
            tooltip: 'Plantillas',
            icon: const Icon(Icons.bookmarks_outlined),
            onSelected: (v) => v == 'usar' ? _usarPlantilla() : _guardarPlantilla(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'usar', child: ListTile(leading: Icon(Icons.bookmark_outline), title: Text('Usar plantilla'))),
              PopupMenuItem(
                  value: 'guardar', child: ListTile(leading: Icon(Icons.bookmark_add_outlined), title: Text('Guardar como plantilla'))),
            ],
          ),
      ]),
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
                  label: Text(bloqueado && forzado ? 'Guardar (forzado)' : 'Guardar'),
                ),
              ),
            ),
    );
  }

  void _cambiarTipo(String t) {
    setState(() {
      _t.tipo = t;
      if (widget.servicio && !_externo) _lineaId = _recursos?['linea_stx'] as String? ?? _lineaId;
      // Las secciones extra dependen del tipo
      if (_otro != null && !((_esCruce && _otro!.esViaje) || (_esViaje && !_otro!.esViaje))) _quitarNac();
      if (!_esViaje) _ext = null;
      if (_viajeBase == null) _quitarReg();
    });
    _revisar();
  }

  void _quitarNac() {
    _otro?.dispose();
    _otro = null;
    if (!_esViaje) _quitarReg();
  }

  String? get _patioStx => _de('lugares').where((l) => l['tipo'] == 'patio_stx').firstOrNull?['nombre'] as String?;

  void _quitarReg() {
    _reg?.dispose();
    _reg = null;
  }

  /// Viaje al que se le arma el regreso: el principal o la sección nacional.
  _Tramo? get _viajeBase => _esViaje ? _t : (_otro?.esViaje == true ? _otro : null);

  void _alternarNac(bool si) {
    setState(() {
      if (si) {
        final stx = _patioStx;
        if (_esViaje) {
          // Nacional + cruce. Expo: el cruce sale de STX; impo: el cruce llega a STX
          _ext = null;
          _otro = _Tramo(area: 'americano', tipo: 'cruce_transfer', fecha: _t.fecha, carga: _t.carga);
          if (_sentido == 'expo') {
            _otro!.origen = stx;
          } else {
            _otro!.destino = stx;
          }
        } else {
          // Cruce + nacional. Expo: el nacional llega a STX; impo: sale de STX
          _otro = _Tramo(area: 'nacional', tipo: 'viaje_nacional', fecha: _t.fecha, carga: _t.carga);
          if (_sentido == 'expo') {
            _otro!.destino = stx;
          } else {
            _otro!.origen = stx;
          }
        }
      } else {
        _quitarNac();
      }
    });
    if (si) _cargarRecursos();
  }

  void _alternarReg(bool si) {
    setState(() {
      if (si) {
        final b = _viajeBase!;
        _reg = _Tramo(area: 'nacional', tipo: 'viaje_nacional', fecha: b.fecha, origen: b.destino, destino: b.origen, carga: 'vacia')
          ..unidadId = b.unidadId
          ..operadorId = b.operadorId;
      } else {
        _quitarReg();
      }
    });
    if (si) _cargarRecursos();
  }

  List<Widget> _campos() {
    final clientes = [for (final c in (_recursos?['clientes'] as List? ?? const [])) '$c'];
    // Servicio a cliente no captura trompos; despacho sin permiso de STX solo trompos y cruces de otras líneas.
    final tipos = _nacional
        ? (_id != null && esExterno(_tipo)
            ? tiposNacional
            : (widget.servicio
                ? const ['viaje_nacional', 'colocacion']
                : (_soloDespacho ? const ['trompo'] : const ['viaje_nacional', 'colocacion', 'trompo'])))
        : (widget.servicio
            ? const ['cruce_transfer', 'colocacion']
            : (_soloDespacho ? const ['cruce_transfer', 'cruce_b1', 'trompo'] : tiposAmericano));
    final estilo = Theme.of(context).textTheme.titleSmall;
    return [
      // Servicios armados y tramos de una orden eligen el área; desde un tablero se queda la de ese tablero
      // (nacional: viajes + servicio completo con cruce; cruces: cruces + servicio completo con nacional)
      if ((widget.elegirArea || (_ordenId != null && !widget.areaFija)) && _id == null) ...[
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'americano', label: Text('Internacional'), icon: Icon(Icons.swap_horiz)),
            ButtonSegment(value: 'nacional', label: Text('Nacional'), icon: Icon(Icons.route)),
          ],
          selected: {_area},
          onSelectionChanged: (s) {
            setState(() {
              _t.area = s.first;
              _t.unidadId = _t.operadorId = _t.operador2Id = null;
            });
            _cambiarTipo(_nacional ? 'viaje_nacional' : 'cruce_transfer');
            _cargarRecursos();
          },
        ),
        const SizedBox(height: 12),
      ],
      Text('Tipo', style: estilo),
      if (_soloDespacho)
        Text(
            _nacional
                ? 'Despacho nacional captura trompos. Los viajes y colocaciones de STX los crea servicio a cliente o el supervisor; tú los completas y despachas.'
                : 'Aquí capturas cruces de Millennial o Jigsaw y trompos. Los servicios de STX los crea servicio a cliente o el supervisor; tú los completas y despachas.',
            style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final t in tipos)
          ChoiceChip(
            avatar: Icon(iconoTipo(t), size: 18),
            label: Text(t == 'colocacion' && _nacional ? 'Colocación nacional' : tiposMovimiento[t]!),
            selected: _tipo == t,
            onSelected: _soloCompleta ? null : (_) => _cambiarTipo(t),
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
      if (_tipo == 'colocacion' && _nacional) ...[
        const SizedBox(height: 6),
        Text('Movimiento local dentro de México (no cruza).', style: Theme.of(context).textTheme.bodySmall),
      ],
      const SizedBox(height: 12),
      if (!_esTrompo)
        Wrap(spacing: 16, runSpacing: 8, children: [
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'expo', label: Text('Expo')), ButtonSegment(value: 'impo', label: Text('Impo'))],
            selected: {_sentido},
            onSelectionChanged: _soloCompleta ? null : (s) => setState(() => _sentido = s.first),
          ),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'cargada', label: Text('Cargada')),
              ButtonSegment(value: 'vacia', label: Text('Vacía'))
            ],
            selected: {_t.carga == 'trompo' ? 'cargada' : _t.carga},
            onSelectionChanged: _soloCompleta ? null : (s) => setState(() => _t.carga = s.first),
          ),
        ]),
      const SizedBox(height: 12),
      DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: _de('lineas').any((l) => l['id'] == _lineaId) ? _lineaId : null,
        decoration: InputDecoration(
            labelText: _externo ? 'Transfer externo (línea)' : 'Línea', helperText: 'Las mismas de "Líneas de caseta"'),
        items: [
          const DropdownMenuItem(value: null, child: Text('Sin línea')),
          for (final l in _de('lineas'))
            if (!_soloDespacho || _esTrompo || l['grupo'] == 'excepcion' || l['id'] == _lineaId)
              DropdownMenuItem(value: '${l['id']}', child: Text('${l['nombre']}')),
        ],
        onChanged: (widget.servicio && !_externo) || _soloCompleta ? null : (v) => setState(() => _lineaId = v),
      ),
      const SizedBox(height: 8),
      if (_soloCompleta)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const ListTile(
            dense: true,
            leading: Icon(Icons.lock_outline),
            title: Text('Completa caja, tracto, operadores, carta porte, AVC y notas'),
            subtitle: Text('Tipo, cliente, referencia, ruta y cita los cambia servicio a cliente o el supervisor. '
                'Para un stop nuevo usa "Solicitar stop".'),
          ),
        ),
      IgnorePointer(
        ignoring: _soloCompleta,
        child: _Sugerencias(
        controlador: _cliente,
        etiqueta: _pideRef ? 'Cliente *' : 'Cliente',
        opciones: {...[for (final c in _catClientes) '${c['nombre']}'], ...clientes}.toList(),
        alCambiar: () => setState(() {}),
      ),
      ),
      if (_clienteCat != null && !_soloCompleta) _historialCliente(),
      if (texto(_clienteCat?['instrucciones']).isNotEmpty)
        Card(
          color: const Color(0xFFFFF8E1),
          margin: const EdgeInsets.only(top: 6),
          child: ListTile(
            dense: true,
            leading: const Icon(Icons.info_outline, color: Color(0xFFEF6C00)),
            title: Text('Instrucciones de ${_clienteCat!['nombre']}'),
            subtitle: Text('${_clienteCat!['instrucciones']}'),
          ),
        ),
      if (!_esTrompo) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _caja,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: _externo ? 'Caja *' : 'Caja'),
              onChanged: (v) {
                if (v.trim().length <= 1) setState(() {}); // aparece o se quita "Avisarme cuando llegue"
                _revisar();
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _guia,
              enabled: !_soloCompleta,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: _pideRef ? 'Guía / referencia *' : 'Guía / referencia'),
            ),
          ),
        ]),
        if (_caja.text.trim().isNotEmpty && !_externo)
          CheckboxListTile(
            value: _avisarCaja,
            onChanged: (v) => setState(() => _avisarCaja = v ?? false),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Avisarme cuando llegue la caja a STX'),
            subtitle: const Text('Llega una notificación cuando caseta registre su entrada'),
          ),
      ],
      if (_nacional && !widget.servicio) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _refExterna,
          enabled: !_soloCompleta,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Número de viaje del cliente o de TSI'),
        ),
      ],
      const SizedBox(height: 16),
      Text(_otro == null ? 'Ruta' : _tituloSeccion(_t), style: estilo),
      ..._seccion(_t),
      if (_armable && (_esCruce || _esViaje)) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 4, children: [
          if (_esCruce || _esViaje)
            FilterChip(
              avatar: const Icon(Icons.add_road, size: 18),
              label: Text(_esViaje ? 'Servicio completo (+ cruce)' : 'Servicio completo (+ nacional)'),
              selected: _otro != null,
              onSelected: _alternarNac,
            ),
          if (_viajeBase != null)
            FilterChip(
              avatar: const Icon(Icons.loop, size: 18),
              label: const Text('Redondo (+ regreso)'),
              selected: _reg != null,
              onSelected: _alternarReg,
            ),
        ]),
      ],
      if (_otro != null)
        ..._tarjeta(_tituloSeccion(_otro!), _otro!.esViaje ? Icons.route : Icons.swap_horiz, () => _alternarNac(false), [
          if (!_otro!.esViaje)
            Wrap(spacing: 6, children: [
              for (final tc in [if (widget.servicio) 'cruce_transfer' else ...['cruce_transfer', 'cruce_b1']])
                ChoiceChip(
                  label: Text(tiposMovimiento[tc]!),
                  selected: _otro!.tipo == tc,
                  onSelected: (_) {
                    setState(() => _otro!.tipo = tc);
                    _revisar(_otro);
                  },
                ),
            ]),
          ..._seccion(_otro!),
        ]),
      if (_reg != null) ..._tarjeta('Regreso', Icons.loop, () => _alternarReg(false), _seccion(_reg!)),
      // El AVC lo llena despacho americano al completar el cruce
      if (_conAvc && !widget.servicio) ...[
        const SizedBox(height: 16),
        Text('AVC', style: estilo),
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
      if (!widget.servicio && _cruceT != null) ...[
        const SizedBox(height: 16),
        Text('Autorización', style: estilo),
        Text(
          _cruceT?.esB1 == true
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
      if (!_esTrompo && !_externo) ..._campoAmarre(),
      if (_ponePrecio) ..._campoPrecio(),
    ];
  }

  /// ¿Lleva equipo de amarre? Cuántas bandas, gatas, etc. (1 o 2 casi siempre).
  List<Widget> _campoAmarre() {
    final lleva = _amarre.isNotEmpty;
    return [
      const SizedBox(height: 12),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: const Icon(Icons.link),
        title: const Text('Equipo de amarre'),
        subtitle: Text(lleva ? textoAmarre(_amarre) : 'No lleva (bandas, gatas, cadenas…)'),
        value: lleva,
        onChanged: (v) => setState(() {
          _amarre.clear();
          if (v) _amarre['bandas'] = 2;
        }),
      ),
      if (lleva)
        for (final e in equiposAmarre.entries)
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 4),
            child: Row(children: [
              SizedBox(width: 130, child: Text(e.value)),
              Expanded(
                child: Wrap(spacing: 6, children: [
                  for (final n in const [0, 1, 2, 3, 4])
                    ChoiceChip(
                      label: Text(n == 0 ? 'No' : '$n'),
                      selected: (_amarre[e.key] ?? 0) == n,
                      onSelected: (_) => setState(() {
                        if (n == 0) {
                          _amarre.remove(e.key);
                        } else {
                          _amarre[e.key] = n;
                        }
                      }),
                    ),
                ]),
              ),
            ]),
          ),
    ];
  }

  List<Widget> _campoPrecio() {
    final sug = _sugerido;
    return [
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: _precio,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Precio al cliente',
              prefixText: '\$ ',
              helperText: sug == null ? 'Sin tarifa para esta ruta' : 'Tarifa: ${sug.$3}',
            ),
          ),
        ),
        const SizedBox(width: 8),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 'USD', label: Text('USD')), ButtonSegment(value: 'MXN', label: Text('MXN'))],
          selected: {_moneda},
          onSelectionChanged: (x) => setState(() => _moneda = x.first),
        ),
      ]),
      if (sug != null && leerDinero(_precio.text) != sug.$1)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() {
              _precio.text = sug.$1.toStringAsFixed(2);
              _moneda = sug.$2;
            }),
            icon: const Icon(Icons.auto_fix_high),
            label: Text('Usar tarifa ${dinero(sug.$1, sug.$2)}'),
          ),
        ),
    ];
  }

  /// "Cruce (después del nacional)", "Nacional (antes del cruce)"…
  String _tituloSeccion(_Tramo t) {
    final nacionalPrimero = _sentido == 'expo';
    if (t.esViaje) return 'Nacional ${nacionalPrimero ? '(antes del cruce)' : '(después del cruce)'}';
    return 'Cruce ${nacionalPrimero ? '(después del nacional)' : '(antes del nacional)'}';
  }

  List<Widget> _tarjeta(String titulo, IconData icono, VoidCallback quitar, List<Widget> hijos) => [
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Icon(icono, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(titulo, style: Theme.of(context).textTheme.titleSmall)),
                IconButton(tooltip: 'Quitar sección', icon: const Icon(Icons.close), onPressed: quitar),
              ]),
              Padding(padding: const EdgeInsets.only(right: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: hijos)),
            ]),
          ),
        ),
      ];

  /// Ruta, fecha, asignación y carta porte de un tramo.
  List<Widget> _seccion(_Tramo t) {
    final unidad = _buscarEn('unidades', t.unidadId, t.area);
    final op1 = _buscarEn('operadores', t.operadorId, t.area);
    final op2 = _buscarEn('operadores', t.operador2Id, t.area);
    final superviso = _rec[t.area]?['superviso'] == true;
    final externo = esExterno(t.tipo);
    final principal = t == _t;
    return [
      ...[
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: _CampoLugar(
              etiqueta: 'Origen',
              valor: t.origen,
              detalle: _detalleLugar(t.origen),
              alTocar: _soloCompleta ? null : () => _elegirLugar('Origen', t.origen, (v) => setState(() => t.origen = v), lado: _lado(t, true)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _CampoLugar(
              etiqueta: 'Destino',
              valor: t.destino,
              detalle: _detalleLugar(t.destino),
              alTocar: _soloCompleta ? null : () => _elegirLugar('Destino', t.destino, (v) => setState(() => t.destino = v), lado: _lado(t, false)),
            ),
          ),
        ]),
      ],
      if (t.esViaje) ...[
        for (var i = 0; i < t.paradas.length; i++)
          Row(children: [
            Expanded(
              child: _CampoLugar(
                etiqueta: 'Stop ${i + 1}',
                valor: t.paradas[i],
                detalle: _detalleLugar(t.paradas[i]),
                alTocar: _soloCompleta ? null : () => _elegirLugar('Stop ${i + 1}', t.paradas[i], (v) => setState(() => t.paradas[i] = v), lado: 'mx'),
              ),
            ),
            if (!_soloCompleta)
            IconButton(
              tooltip: 'Quitar stop',
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: () => setState(() => t.paradas.removeAt(i)),
            ),
          ]),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (_soloCompleta)
            TextButton.icon(
              onPressed: () => _solicitarStop(),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: const Text('Solicitar stop'),
            )
          else
            TextButton.icon(
              onPressed: () => _elegirLugar('Stop ${t.paradas.length + 1}', null, (v) {
                if (v != null) setState(() => t.paradas.add(v));
              }, lado: 'mx'),
              icon: const Icon(Icons.add_location_alt_outlined),
              label: const Text('Agregar stop'),
            ),
          FilterChip(
            avatar: const Icon(Icons.timelapse, size: 18),
            label: const Text('Corto (mismo día)'),
            selected: t.corto,
            onSelected: _soloCompleta ? null : (v) => setState(() => t.corto = v),
          ),
          if (t == _reg)
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'cargada', label: Text('Cargada')),
                ButtonSegment(value: 'vacia', label: Text('Vacía'))
              ],
              selected: {t.carga},
              onSelectionChanged: (s) => setState(() => t.carga = s.first),
            ),
        ]),
      ],
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: IgnorePointer(
            ignoring: _soloCompleta,
            child: CampoFecha(
            etiqueta: 'Fecha',
            valor: fechaIso(t.fecha),
            alCambiar: (v) {
              if (v == null) return;
              setState(() => t.fecha = DateTime.parse(v));
              if (principal) {
                _cargarRecursos();
              } else {
                _revisar(t);
              }
            },
          ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            onTap: () async {
              final h = await showTimePicker(context: context, initialTime: t.cita ?? TimeOfDay.now());
              if (h != null) setState(() => t.cita = h);
            },
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: 'Hora de cita',
                suffixIcon: t.cita == null
                    ? const Icon(Icons.schedule)
                    : IconButton(icon: const Icon(Icons.clear), tooltip: 'Quitar hora', onPressed: () => setState(() => t.cita = null)),
              ),
              child: Text(t.cita == null ? 'Sin hora' : t.cita!.format(context)),
            ),
          ),
        ),
      ]),
      // Desde 3.6.0 servicio a cliente no asigna: tracto y operadores los pone despacho
      if (!externo && !widget.servicio) ...[
        const SizedBox(height: 12),
        Text(t.area == 'nacional' ? 'Asignación (tractos y operadores de nacional)' : 'Asignación (tractos y operadores de cruce)',
            style: Theme.of(context).textTheme.bodySmall),
        _Campo(
          icono: Icons.local_shipping_outlined,
          etiqueta: 'Tracto',
          valor: unidad == null ? null : '${unidad['numero']}',
          detalle: unidad == null ? null : _detalleUnidad(unidad),
          alTocar: () => _elegir(
            t: t,
            titulo: 'Tracto',
            clave: 'unidades',
            actual: t.unidadId,
            nombre: (u) => '${u['numero']}',
            detalle: _detalleUnidad,
            alElegir: (v) => setState(() {
              t.unidadId = v;
              // Si el tracto tiene operador fijo y no hay operador, se propone
              final u = _buscarEn('unidades', v, t.area);
              if (t.operadorId == null && u?['operador_asignado_id'] != null &&
                  _buscarEn('operadores', '${u!['operador_asignado_id']}', t.area) != null) {
                t.operadorId = '${u['operador_asignado_id']}';
              }
            }),
          ),
          alQuitar: t.unidadId == null
              ? null
              : () {
                  setState(() => t.unidadId = null);
                  _revisar(t);
                },
        ),
        _Campo(
          icono: Icons.person_outline,
          etiqueta: t.esB1 ? 'Operador 1' : 'Operador',
          valor: op1?['nombre'] as String?,
          detalle: op1 == null ? null : _detalleOperador(op1),
          alTocar: () => _elegir(
            t: t,
            titulo: 'Operador',
            clave: 'operadores',
            actual: t.operadorId,
            excluir: t.esB1 ? t.operador2Id : null,
            nombre: (o) => '${o['nombre']}',
            detalle: _detalleOperador,
            alElegir: (v) => setState(() => t.operadorId = v),
          ),
          alQuitar: t.operadorId == null
              ? null
              : () {
                  setState(() => t.operadorId = null);
                  _revisar(t);
                },
        ),
        if (t.esB1)
          _Campo(
            icono: Icons.group_outlined,
            etiqueta: 'Operador 2 (team, opcional)',
            valor: op2?['nombre'] as String?,
            detalle: op2 == null ? null : _detalleOperador(op2),
            alTocar: () => _elegir(
              t: t,
              titulo: 'Operador 2',
              clave: 'operadores',
              actual: t.operador2Id,
              excluir: t.operadorId,
              nombre: (o) => '${o['nombre']}',
              detalle: _detalleOperador,
              alElegir: (v) => setState(() => t.operador2Id = v),
            ),
            alQuitar: t.operador2Id == null ? null : () => setState(() => t.operador2Id = null),
          ),
        if (t.bloqueos.isNotEmpty || t.avisos.isNotEmpty) ...[
          const SizedBox(height: 8),
          _Disponibilidad(bloqueos: t.bloqueos, avisos: t.avisos),
          if (t.bloqueos.isNotEmpty && superviso) ...[
            const SizedBox(height: 8),
            TextField(
              controller: t.forzar,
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
      if (t.esViaje && !widget.servicio) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: t.cpFolio,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Folio de carta porte'),
            ),
          ),
          const SizedBox(width: 12),
          FilterChip(
            label: const Text('Carta porte lista'),
            selected: t.cpLista,
            onSelected: (v) {
              setState(() => t.cpLista = v);
              _revisar(t);
            },
          ),
        ]),
      ],
    ];
  }
}

/// Lugar elegido del catálogo.
class _CampoLugar extends StatelessWidget {
  final String etiqueta;
  final String? valor;
  final String? detalle; // país · estado · ciudad · dirección
  final VoidCallback? alTocar; // nulo = solo lectura
  const _CampoLugar({required this.etiqueta, required this.valor, required this.alTocar, this.detalle});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: InkWell(
          onTap: alTocar,
          child: InputDecorator(
            decoration: InputDecoration(
                labelText: '$etiqueta *',
                enabled: alTocar != null,
                suffixIcon: Icon(alTocar == null ? Icons.lock_outline : Icons.search),
                helperText: detalle,
                helperMaxLines: 2),
            child: Text(valor ?? 'Elegir', style: valor == null ? TextStyle(color: Theme.of(context).colorScheme.primary) : null),
          ),
        ),
      );
}

/// Lista de lugares con búsqueda y alta de uno nuevo.
class _SelectorLugar extends StatefulWidget {
  final String titulo;
  final List<Fila> lugares;
  final String? actual;
  final Future<String> Function(Fila datos) alta;
  final String? lado; // país del lugar nuevo por omisión
  const _SelectorLugar({required this.titulo, required this.lugares, required this.actual, required this.alta, this.lado});

  @override
  State<_SelectorLugar> createState() => _SelectorLugarState();
}

class _SelectorLugarState extends State<_SelectorLugar> {
  String _q = '';
  bool _guardando = false;

  Future<void> _agregar() async {
    final nombre = TextEditingController(text: _q.trim().toUpperCase());
    final ciudad = TextEditingController();
    final direccion = TextEditingController();
    var tipo = 'bodega', lado = widget.lado ?? 'mx';
    String? estado;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Nuevo lugar'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: nombre,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Nombre'),
            ),
            DropdownButtonFormField<String>(
              initialValue: tipo,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Tipo'),
              items: [for (final e in tiposLugar.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => set(() => tipo = v ?? tipo),
            ),
            DropdownButtonFormField<String>(
              initialValue: lado,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'País'),
              items: const [
                DropdownMenuItem(value: 'mx', child: Text('México')),
                DropdownMenuItem(value: 'us', child: Text('EE.UU.')),
              ],
              onChanged: (v) => set(() {
                if (v != lado) estado = null;
                lado = v ?? 'mx';
              }),
            ),
            InkWell(
              onTap: () async {
                final e = await elegirEstado(c, lado);
                if (e != null) set(() => estado = e);
              },
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Estado', suffixIcon: Icon(Icons.arrow_drop_down)),
                child: Text(estado ?? 'Elegir'),
              ),
            ),
            TextField(
                controller: ciudad, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Ciudad')),
            TextField(controller: direccion, decoration: const InputDecoration(labelText: 'Dirección')),
          ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Agregar')),
          ],
        ),
      ),
    );
    // (el controlador no se libera aquí: el diálogo aún lo usa mientras se cierra)
    final n = nombre.text.trim().toUpperCase();
    if (ok != true || n.isEmpty || !mounted) return;
    setState(() => _guardando = true);
    try {
      await widget.alta({
        'nombre': n,
        'tipo': tipo,
        'lado': lado,
        'estado': estado,
        'ciudad': ciudad.text.trim(),
        'direccion': direccion.text.trim(),
      });
      if (mounted) Navigator.pop(context, (n,));
    } catch (e) {
      if (mounted) {
        setState(() => _guardando = false);
        avisar(context, mensajeDeError(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toUpperCase();
    final lista = [
      for (final l in widget.lugares)
        if (q.isEmpty ||
            '${l['nombre']} ${l['estado'] ?? ''} ${l['ciudad'] ?? ''} ${l['direccion'] ?? ''}'.toUpperCase().contains(q))
          l
    ]..sort((a, b) => '${a['nombre']}'.compareTo('${b['nombre']}'));
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text(widget.titulo, style: Theme.of(context).textTheme.titleMedium)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            autofocus: true,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por nombre, estado, ciudad o dirección'),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        ListTile(
          leading: _guardando
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.add_location_alt_outlined),
          title: Text(q.isEmpty ? 'Agregar lugar nuevo' : 'Agregar "$q" como lugar nuevo'),
          onTap: _guardando ? null : _agregar,
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(children: [
            for (final l in lista)
              ListTile(
                selected: l['nombre'] == widget.actual,
                leading: const Icon(Icons.place_outlined),
                title: Text('${l['nombre']}'),
                subtitle: Text(
                  [
                    tiposLugar[l['tipo']] ?? '',
                    ubicacionLugar(l),
                    if (texto(l['direccion']).isNotEmpty) texto(l['direccion']),
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, ('${l['nombre']}',)),
              ),
            if (lista.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin resultados'))),
          ]),
        ),
      ]),
    );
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
  final VoidCallback? alCambiar;
  const _Sugerencias({required this.controlador, required this.etiqueta, required this.opciones, this.alCambiar});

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
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: widget.etiqueta),
          onChanged: (_) => widget.alCambiar?.call(),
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
                children: [
                  for (final o in opciones)
                    ListTile(
                        dense: true,
                        title: Text(o),
                        onTap: () {
                          alElegir(o);
                          widget.alCambiar?.call();
                        })
                ],
              ),
            ),
          ),
        ),
      );
}
