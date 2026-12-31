import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../taller/datos_taller.dart' show Fila, fechaIso;

/// Acceso a los datos de operaciones. Todo cambio pasa por funciones del
/// servidor que validan permisos y revisan la disponibilidad.
/// En las pruebas se reemplaza por una fuente con datos fijos.
class FuenteOps {
  const FuenteOps();

  static SupabaseClient get _db => Supabase.instance.client;
  static List<Fila> _lista(dynamic r) => [for (final m in (r as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
  static Fila _fila(dynamic r) => Map<String, dynamic>.from(r as Map);

  Future<List<Fila>> tablero(DateTime desde, DateTime hasta, {String? area}) async => _lista(await _db.rpc('ops_tablero',
      params: {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta), 'p_area': area}));

  Future<Fila> movimiento(String id) async => _fila(await _db.rpc('ops_movimiento', params: {'p_id': id}));

  Future<Fila> recursos(DateTime fecha, String? area) async =>
      _fila(await _db.rpc('ops_recursos', params: {'p_fecha': fechaIso(fecha), 'p_area': area}));

  Future<Fila> disponibilidad(Fila p) async => _fila(await _db.rpc('ops_disponibilidad', params: {'p': p}));

  Future<Fila> guardar(Fila p) async => _fila(await _db.rpc('ops_guardar_movimiento', params: {'p': p}));

  Future<void> cambiarEstado(String id, String campo, String estado, {String? nota}) =>
      _db.rpc('ops_cambiar_estado', params: {'p_id': id, 'p_campo': campo, 'p_estado': estado, 'p_nota': nota});

  Future<void> marcar(String id, Fila p) => _db.rpc('ops_marcar', params: {'p_id': id, 'p': p});

  Future<void> cancelar(String id, String motivo) => _db.rpc('ops_cancelar', params: {'p_id': id, 'p_motivo': motivo});

  Future<Fila> reporte(DateTime desde, DateTime hasta, {String? area}) async => _fila(await _db.rpc('ops_reporte',
      params: {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta), 'p_area': area}));

  Future<String> guardarLugar(Fila p) async => await _db.rpc('ops_guardar_lugar', params: {'p': p}) as String;

  /// Recuerda cómo viene escrito un operador o tracto en las listas.
  Future<void> guardarAlias(String tipo, String texto, String id) =>
      _db.rpc('ops_guardar_alias', params: {'p_tipo': tipo, 'p_texto': texto, 'p_id': id});

  // --- Fase 2: seguimiento, hitos, ofertas, órdenes y entrega de turno
  Future<void> seguimiento(String id, String tipo, {String? nota}) =>
      _db.rpc('ops_seguimiento', params: {'p_id': id, 'p_tipo': tipo, 'p_nota': nota});

  Future<void> hito(String id, String hito, {String? parada}) =>
      _db.rpc('ops_hito', params: {'p_id': id, 'p_hito': hito, 'p_parada': parada});

  Future<void> ofrecer(String id, String operador, {String? nota}) =>
      _db.rpc('ops_ofrecer', params: {'p_id': id, 'p_operador': operador, 'p_nota': nota});

  Future<Fila> responderOferta(String oferta, bool acepto, {String? motivo}) async => _fila(await _db
      .rpc('ops_responder_oferta', params: {'p_oferta': oferta, 'p_acepto': acepto, 'p_motivo': motivo}));

  Future<List<Fila>> ordenes(DateTime desde, DateTime hasta) async =>
      _lista(await _db.rpc('ops_ordenes', params: {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta)}));

  Future<Fila> orden(String id) async => _fila(await _db.rpc('ops_orden', params: {'p_id': id}));

  Future<Fila> guardarOrden(Fila p) async => _fila(await _db.rpc('ops_guardar_orden', params: {'p': p}));

  Future<void> estadoOrden(String id, String estado, {String? motivo}) =>
      _db.rpc('ops_estado_orden', params: {'p_id': id, 'p_estado': estado, 'p_motivo': motivo});

  Future<void> ordenarTramos(String orden, List<String> ids) =>
      _db.rpc('ops_ordenar_tramos', params: {'p_orden': orden, 'p_ids': ids});

  Future<Fila> resumenTurno(String area) async => _fila(await _db.rpc('ops_resumen_turno', params: {'p_area': area}));

  Future<void> entregarTurno(String area, String recibe, String? notas) =>
      _db.rpc('ops_entregar_turno', params: {'p_area': area, 'p_recibe': recibe, 'p_notas': notas});

  Future<void> recibirTurno(String id) => _db.rpc('ops_recibir_turno', params: {'p_id': id});

  // --- 3.5.0: servicio a cliente
  /// Permisos del usuario en servicio a cliente (se fijan al abrir Operaciones).
  static bool comercial = false; // clientes, tarifas, precios y cierre
  static bool factura = false; // marca lo facturado

  Future<List<Fila>> clientes() async => _lista(await _db.rpc('ops_clientes'));
  Future<Fila> cliente(String id) async => _fila(await _db.rpc('ops_cliente', params: {'p_id': id}));
  Future<String> guardarCliente(Fila p) async => await _db.rpc('ops_guardar_cliente', params: {'p': p}) as String;
  /// Sale del catálogo; los viajes conservan el nombre del cliente.
  Future<void> borrarCliente(String id) => _db.rpc('ops_borrar_cliente', params: {'p_id': id});
  Future<List<Fila>> tarifas() async => _lista(await _db.rpc('ops_tarifas'));
  Future<String> guardarTarifa(Fila p) async => await _db.rpc('ops_guardar_tarifa', params: {'p': p}) as String;
  Future<Fila> importarTarifas(List<Fila> filas) async => _fila(await _db.rpc('ops_importar_tarifas', params: {'p_filas': filas}));
  Future<List<Fila>> plantillas() async => _lista(await _db.rpc('ops_plantillas'));
  Future<String> guardarPlantilla(Fila p) async => await _db.rpc('ops_guardar_plantilla', params: {'p': p}) as String;
  Future<void> borrarPlantilla(String id) => _db.rpc('ops_borrar_plantilla', params: {'p_id': id});
  Future<void> precio(String id, num? precio, String moneda) =>
      _db.rpc('ops_precio', params: {'p_id': id, 'p_precio': precio, 'p_moneda': moneda});
  Future<List<Fila>> documentos(String mov) async => _lista(await _db.rpc('ops_documentos', params: {'p_mov': mov}));
  Future<void> facturacion(String id, String accion, {String? folio}) =>
      _db.rpc('ops_facturacion', params: {'p_id': id, 'p_accion': accion, 'p_folio': folio});
  Future<List<Fila>> indicadoresClientes(DateTime desde, DateTime hasta) async => _lista(
      await _db.rpc('ops_indicadores_clientes', params: {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta)}));

  /// Sube un documento del movimiento (POD, carta porte, factura, evidencia) y lo registra.
  Future<void> subirDocumento(String mov, String tipo, String nombre, Uint8List bytes) async {
    final n = nombre.toLowerCase();
    final (ext, mime) = n.endsWith('.pdf')
        ? ('pdf', 'application/pdf')
        : n.endsWith('.png')
            ? ('png', 'image/png')
            : n.endsWith('.webp')
                ? ('webp', 'image/webp')
                : ('jpg', 'image/jpeg');
    final ruta = 'mov/$mov/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await _db.storage.from('operaciones').uploadBinary(ruta, bytes, fileOptions: FileOptions(contentType: mime));
    await _db.rpc('ops_agregar_documento', params: {'p_mov': mov, 'p_tipo': tipo, 'p_nombre': nombre, 'p_ruta': ruta});
  }

  Future<void> borrarDocumento(String id) async {
    final ruta = await _db.rpc('ops_borrar_documento', params: {'p_id': id}) as String?;
    if (ruta != null) {
      try {
        await _db.storage.from('operaciones').remove([ruta]);
      } catch (_) {}
    }
  }

  /// Revisión de documentos de salida: 'autorizar' (con motivo) o 'revisar' (caseta revisa de nuevo).
  Future<void> resolverSalida(String id, String accion, String? motivo) =>
      _db.rpc('ops_resolver_salida', params: {'p_mov': id, 'p_accion': accion, 'p_motivo': motivo});

  Future<String> urlDocumento(String ruta) => _db.storage.from('operaciones').createSignedUrl(ruta, 600);

  Future<void> guardarJornada(String operador, DateTime fecha, String? estado, {String? nota}) => _db.rpc(
      'ops_guardar_jornada',
      params: {'p_operador': operador, 'p_fecha': fechaIso(fecha), 'p_estado': estado, 'p_nota': nota});

  /// Marca (o quita, con estado nulo) varios días seguidos: vacaciones, incapacidad…
  Future<void> guardarJornadaRango(String operador, DateTime desde, DateTime hasta, String? estado, {String? nota}) =>
      _db.rpc('ops_guardar_jornada_rango', params: {
        'p_operador': operador, 'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta), 'p_estado': estado, 'p_nota': nota});

  /// Todos los operadores activos con su marca "Opera para STX" (supervisor).
  Future<List<Fila>> operadoresStx() async => _lista(await _db.rpc('ops_operadores_stx'));

  Future<void> marcarOperaStx(String id, bool valor) =>
      _db.rpc('ops_marcar_opera_stx', params: {'p_id': id, 'p_valor': valor});

  /// Estatus de una aduana ('mx' o 'us'): verde, rojo, dot, rayos_x, k9, otra; nulo = sin dato.
  Future<void> aduana(String id, String lado, String? resultado, {DateTime? liberado, String? nota}) =>
      _db.rpc('ops_aduana', params: {
        'p_id': id,
        'p_lado': lado,
        'p_resultado': resultado,
        'p_liberado': liberado?.toUtc().toIso8601String(),
        'p_nota': nota,
      });

  /// Despacho pide un stop; servicio a cliente o el supervisor lo autoriza.
  Future<void> solicitarStop(String mov, String lugar, {String? nota}) =>
      _db.rpc('ops_solicitar_stop', params: {'p_mov': mov, 'p_lugar': lugar, 'p_nota': nota});
  Future<void> resolverSolicitud(String id, bool autorizar, {String? motivo}) =>
      _db.rpc('ops_resolver_solicitud', params: {'p_id': id, 'p_autorizar': autorizar, 'p_motivo': motivo});

  /// Entregas de turno que me faltan por recibir (se muestran al iniciar sesión).
  Future<List<Fila>> turnoPendiente() async => _lista(await _db.rpc('ops_turno_pendiente'));

  /// Equipo de amarre del movimiento: {'bandas': 2, 'gatas': 1}; nulo o vacío = no lleva.
  Future<void> guardarAmarre(String id, Map<String, int>? amarre) =>
      _db.rpc('ops_amarre', params: {'p_id': id, 'p_amarre': (amarre == null || amarre.isEmpty) ? null : amarre});
}

/// Equipo de amarre que servicio a cliente puede pedir.
/// Resultado de cada aduana dentro de CROSSING.
const resultadosAduana = {
  'verde': 'Verde',
  'rojo': 'Rojo (revisión)',
  'dot': 'DOT',
  'rayos_x': 'Rayos X',
  'k9': 'K9',
  'otra': 'Otra inspección',
};

const equiposAmarre = {'bandas': 'Bandas', 'gatas': 'Gatas', 'cadenas': 'Cadenas', 'barras': 'Barras de carga', 'lonas': 'Lonas'};

/// "2 bandas, 1 gata" (vacío si no lleva).
String textoAmarre(dynamic a) {
  if (a is! Map || a.isEmpty) return '';
  return [
    for (final e in a.entries)
      '${e.value} ${(equiposAmarre[e.key] ?? '${e.key}').toLowerCase()}',
  ].join(', ');
}

// ---------------------------------------------------------------------
// Textos y colores
// ---------------------------------------------------------------------

const tiposMovimiento = {
  'cruce_transfer': 'Cruce transfer',
  'cruce_b1': 'Cruce B1',
  'colocacion': 'Colocación',
  'trompo': 'Trompo',
  'viaje_nacional': 'Viaje nacional',
  'recepcion_externo': 'Recepción de transfer externo',
  'entrega_externo': 'Entrega a transfer externo',
};

/// Tipos que da de alta cada área.
const tiposAmericano = ['cruce_transfer', 'cruce_b1', 'colocacion', 'trompo'];
const tiposNacional = ['viaje_nacional', 'colocacion', 'recepcion_externo', 'entrega_externo', 'trompo'];

bool esExterno(Object? tipo) => tipo == 'recepcion_externo' || tipo == 'entrega_externo';

IconData iconoTipo(String? t) => switch (t) {
      'cruce_transfer' => Icons.swap_horiz,
      'cruce_b1' => Icons.flag_outlined,
      'colocacion' => Icons.warehouse_outlined,
      'trompo' => Icons.local_shipping_outlined,
      'recepcion_externo' => Icons.move_to_inbox_outlined,
      'entrega_externo' => Icons.outbox_outlined,
      _ => Icons.route,
    };

/// Estatus de documentos en orden, con el texto que usan en la oficina.
const estadosDocs = <String, String>{
  'layout_pending': 'LAYOUT PENDING',
  'layout_email': 'LAYOUT EMAIL',
  'paper_pending': 'PAPER PENDING',
  'paper_email': 'PAPER EMAIL',
  'printed_documents': 'PRINTED DOCUMENTS',
  'docs_in_process': 'DOCS IN PROCESS',
  'paper_ready': 'PAPER READY',
  'ready': 'READY',
  'crossing': 'CROSSING',
  'closed': 'CLOSED',
};

const ayudaDocs = <String, String>{
  'layout_pending': 'Pendiente de CCP',
  'layout_email': 'CCP en correo',
  'paper_pending': 'CFDI enviado, faltan documentos de cruce',
  'paper_email': 'Documentos en correo',
  'printed_documents': 'Impresos, pendientes de elaborar',
  'docs_in_process': 'Preparación y eManifest',
  'paper_ready': 'Listos, falta que pase el operador',
  'ready': 'Entregados al operador',
  'crossing': 'Cruzando',
  'closed': 'Terminado',
};

Color colorDocs(String? e) => switch (e) {
      'layout_pending' || 'paper_pending' => const Color(0xFFC62828),
      'layout_email' || 'paper_email' => const Color(0xFFEF6C00),
      'printed_documents' || 'docs_in_process' => const Color(0xFF6A1B9A),
      'paper_ready' => const Color(0xFF1565C0),
      'ready' => const Color(0xFF00838F),
      'crossing' => const Color(0xFF2E7D32),
      'closed' => Colors.blueGrey,
      _ => Colors.grey,
    };

const estadosOp = <String, String>{
  'pendiente': 'Por asignar',
  'asignado': 'Asignado',
  'en_camino': 'En camino',
  'en_aduana': 'En aduana',
  'cruzando': 'Cruzando',
  'entregado': 'Entregado',
  'cancelado': 'Cancelado',
};

Color colorOp(String? e) => switch (e) {
      'pendiente' => const Color(0xFFC62828),
      'asignado' => const Color(0xFF1565C0),
      'en_camino' || 'en_aduana' => const Color(0xFFEF6C00),
      'cruzando' => const Color(0xFF2E7D32),
      'entregado' => Colors.blueGrey,
      _ => Colors.grey,
    };

/// Siguientes estatus de operación que tienen sentido desde el actual.
List<String> siguientesOp(String? actual, String? tipo) {
  if (esExterno(tipo)) return actual == 'pendiente' ? const ['entregado'] : const [];
  final cruza = tipo != 'viaje_nacional';
  return switch (actual) {
    'asignado' => ['en_camino'],
    'en_camino' => [if (cruza) 'en_aduana', if (cruza) 'cruzando', 'entregado'],
    'en_aduana' => ['cruzando', 'entregado'],
    'cruzando' => ['entregado'],
    _ => const [],
  };
}

const estadosJornada = <String, String>{
  'trabajando': 'Trabajando',
  'guardia': 'Guardia en STX',
  'descanso': 'Descanso',
  'pidio_dia': 'Pidió el día',
  'falta': 'Falta',
  'incapacidad': 'Incapacidad',
  'vacaciones': 'Vacaciones',
};

Color colorJornada(String? e) => switch (e) {
      'trabajando' => const Color(0xFF2E7D32),
      'guardia' => const Color(0xFF1565C0),
      'descanso' || 'pidio_dia' => const Color(0xFF757575),
      'falta' => const Color(0xFFC62828),
      'incapacidad' || 'vacaciones' => const Color(0xFF6A1B9A),
      _ => const Color(0xFF00897B),
    };

({String texto, Color color})? avcEtiqueta(Fila m) => switch (m['avc_estado']) {
      'vencido' => (texto: 'AVC vencido', color: const Color(0xFFC62828)),
      'por_vencer' => (texto: 'AVC vence ${_diaMes(m['avc_vence'])}', color: const Color(0xFFEF6C00)),
      'rectificacion' => (texto: 'AVC en rectificación', color: const Color(0xFF6A1B9A)),
      'vigente' => (texto: 'AVC al ${_diaMes(m['avc_vence'])}', color: const Color(0xFF2E7D32)),
      _ => null,
    };

String _diaMes(Object? iso) {
  final d = DateTime.tryParse('${iso ?? ''}');
  return d == null ? '' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
}

String texto(Object? v) => v == null ? '' : '$v';

/// "Tracto · Operador / Operador 2"
String asignacionTexto(Fila m) {
  final ops = [m['operador'], m['operador2']].whereType<String>().join(' / ');
  final u = texto(m['unidad']);
  if (u.isEmpty && ops.isEmpty) return 'Sin asignar';
  return [if (u.isNotEmpty) u, if (ops.isNotEmpty) ops].join(' · ');
}

String rutaTexto(Fila m) {
  final o = texto(m['origen']), d = texto(m['destino']);
  if (o.isEmpty && d.isEmpty) return '';
  return '${o.isEmpty ? '?' : o} → ${d.isEmpty ? '?' : d}';
}

/// Seguimiento con un toque: lo que reporta el operador por WhatsApp.
const tiposSeguimiento = <String, (String, IconData)>{
  'reporte': ('Reporta ubicación', Icons.my_location),
  'en_ruta': ('En ruta', Icons.route),
  'fila': ('En fila', Icons.format_list_numbered),
  'bano': ('Parada al baño', Icons.wc),
  'comida': ('Comida', Icons.restaurant),
  'cargando': ('Cargando', Icons.upload_outlined),
  'descargando': ('Descargando', Icons.download_outlined),
  'verde': ('Verde', Icons.check_circle_outline),
  'rojo': ('Rojo (inspección)', Icons.report_outlined),
  'imprevisto': ('Imprevisto', Icons.warning_amber_rounded),
};

/// Seguimiento que pide nota.
const seguimientoConNota = {'reporte', 'imprevisto'};

Color colorSeguimiento(String? t) => switch (t) {
      'verde' => const Color(0xFF2E7D32),
      'rojo' || 'imprevisto' => const Color(0xFFC62828),
      _ => const Color(0xFF455A64),
    };

/// Hitos del viaje nacional en orden.
const hitosViaje = <String, String>{
  'llega_carga': 'Llegó a cargar',
  'sale_carga': 'Salió cargado',
  'llega_destino': 'Llegó a destino',
  'descargado': 'Descargado',
};

const estadosOrden = <String, String>{
  'solicitada': 'Solicitada',
  'confirmada': 'Confirmada',
  'en_proceso': 'En proceso',
  'terminada': 'Terminada',
  'cancelada': 'Cancelada',
};

Color colorOrden(String? e) => switch (e) {
      'solicitada' => const Color(0xFFEF6C00),
      'confirmada' => const Color(0xFF1565C0),
      'en_proceso' => const Color(0xFF2E7D32),
      'terminada' => Colors.blueGrey,
      _ => Colors.grey,
    };

const cajaDe = <String, String>{
  'stx': 'STX',
  'cliente': 'Del cliente',
  'tsi': 'TSI',
  'millennial': 'Millennial',
  'otro': 'Otro',
};


/// Un tramo de una plantilla de ruta.
typedef Tramo = ({String tipo, String? sentido, String? origen, String? destino});

/// Rutas típicas: solo ahorran captura; los tramos se agregan, quitan y reordenan.
const plantillasRuta = <String, List<Tramo>>{
  'Impo al sur (cruza STX)': [
    (tipo: 'cruce_transfer', sentido: 'impo', origen: null, destino: 'STX'),
    (tipo: 'viaje_nacional', sentido: 'impo', origen: 'STX', destino: null),
  ],
  'Impo al sur (la deja un transfer externo)': [
    (tipo: 'recepcion_externo', sentido: 'impo', origen: null, destino: 'STX'),
    (tipo: 'viaje_nacional', sentido: 'impo', origen: 'STX', destino: null),
  ],
  'Expo del sur (cruza STX)': [
    (tipo: 'viaje_nacional', sentido: 'expo', origen: null, destino: 'STX'),
    (tipo: 'cruce_transfer', sentido: 'expo', origen: 'STX', destino: null),
  ],
  'Expo del sur (se la lleva un transfer externo)': [
    (tipo: 'viaje_nacional', sentido: 'expo', origen: null, destino: 'STX'),
    (tipo: 'entrega_externo', sentido: 'expo', origen: 'STX', destino: null),
  ],
  'Expo con colocación en Laredo': [
    (tipo: 'viaje_nacional', sentido: 'expo', origen: null, destino: 'STX'),
    (tipo: 'cruce_transfer', sentido: 'expo', origen: 'STX', destino: null),
    (tipo: 'colocacion', sentido: 'expo', origen: null, destino: null),
  ],
  'Puerta a puerta Jigsaw': [
    (tipo: 'viaje_nacional', sentido: null, origen: null, destino: 'STX'),
    (tipo: 'viaje_nacional', sentido: null, origen: 'STX', destino: 'JIGSAW'),
  ],
  'Solo cruce': [(tipo: 'cruce_transfer', sentido: null, origen: null, destino: null)],
  'Solo viaje nacional': [(tipo: 'viaje_nacional', sentido: null, origen: null, destino: null)],
};

/// Área de un tipo de tramo.
String areaDeTipo(String tipo) =>
    const ['viaje_nacional', 'recepcion_externo', 'entrega_externo'].contains(tipo) ? 'nacional' : 'americano';

/// "Cita en riesgo" o "Cita vencida".
({String texto, Color color})? citaEtiqueta(Fila m) => switch (m['cita_estado']) {
      'en_riesgo' => (texto: 'Cita en riesgo', color: const Color(0xFFEF6C00)),
      'vencida' => (texto: 'Cita vencida', color: const Color(0xFFC62828)),
      _ => null,
    };

String horaCorta(Object? iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Mensaje para Teams con las unidades que STX le puede dar a TSI.
String mensajeUnidadesTsi(List<Fila> unidades, DateTime fecha) {
  final libres = [
    for (final u in unidades)
      if (u['permisionario'] != true &&
          (u['revision']?['bloqueos'] as List? ?? const []).isEmpty &&
          (u['movimientos'] ?? 0) == 0)
        u
  ];
  final f = '${fecha.day.toString().padLeft(2, '0')}/${fecha.month.toString().padLeft(2, '0')}';
  if (libres.isEmpty) return 'Unidades disponibles $f: por el momento no hay unidades libres.';
  return [
    'Unidades disponibles $f:',
    for (final u in libres)
      '• ${u['numero']}${u['operador_asignado'] != null ? ' · ${u['operador_asignado']}' : ''}'
          '${u['libre_en'] != null ? ' · libre en ${u['libre_en']}' : (u['ubicacion'] == 'patio' ? ' · en patio STX' : '')}',
  ].join('\n');
}

// --- Servicio a cliente
const tiposDocumentoOps = {
  'pod': 'POD',
  'carta_porte': 'Carta porte',
  'factura': 'Factura',
  'evidencia': 'Evidencia',
  'otro': 'Otro',
};

/// "$1,750.00 USD"
String dinero(Object? v, [String? moneda]) {
  final n = v is num ? v : num.tryParse('$v');
  if (n == null) return '';
  final partes = n.toStringAsFixed(2).split('.');
  final ent = partes[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return '\$$ent.${partes[1]}${moneda == null ? '' : ' $moneda'}';
}

/// "$1,750.00", "1750", "1.750,00" → 1750
num? leerDinero(String s) {
  var t = s.replaceAll(RegExp(r'[^0-9.,-]'), '');
  if (t.isEmpty) return null;
  if (t.contains(',') && t.contains('.')) {
    t = t.lastIndexOf(',') > t.lastIndexOf('.') ? t.replaceAll('.', '').replaceAll(',', '.') : t.replaceAll(',', '');
  } else if (t.contains(',')) {
    final dec = t.split(',').last;
    t = dec.length == 2 ? t.replaceAll(',', '.') : t.replaceAll(',', '');
  }
  return num.tryParse(t);
}

/// Semáforo de servicio a cliente para un movimiento.
enum Semaforo {
  atencion('Atención', Color(0xFFC62828)),
  porAsignar('Por asignar', Color(0xFFEF6C00)),
  enRuta('En ruta', Color(0xFF1565C0)),
  sinPod('Entregado sin POD', Color(0xFF6A1B9A)),
  porCerrar('Por cerrar', Color(0xFF00838F)),
  listo('Listo para facturar', Color(0xFF2E7D32)),
  facturado('Facturado', Color(0xFF546E7A));

  final String titulo;
  final Color color;
  const Semaforo(this.titulo, this.color);
}

bool sinPodRequerido(Fila m) => const ['trompo', 'recepcion_externo', 'entrega_externo'].contains(m['tipo']);

Semaforo? semaforoDe(Fila m) {
  final op = m['estado_op'];
  if (op == 'cancelado') return null;
  if (m['facturado'] == true) return Semaforo.facturado;
  if (m['listo_facturar'] == true) return Semaforo.listo;
  if (op == 'entregado') {
    return m['pod_recibido'] == true || sinPodRequerido(m) ? Semaforo.porCerrar : Semaforo.sinPod;
  }
  if (motivoAtencion(m).isNotEmpty) return Semaforo.atencion;
  if (op == 'pendiente') return Semaforo.porAsignar;
  return Semaforo.enRuta;
}

/// Por qué un movimiento pide atención (rojo, imprevisto o cita).
String motivoAtencion(Fila m) {
  final u = m['ultimo_seguimiento'];
  return [
    if (u is Map && u['tipo'] == 'rojo') 'Rojo en aduana',
    if (u is Map && u['tipo'] == 'imprevisto') 'Imprevisto${u['nota'] != null ? ': ${u['nota']}' : ''}',
    if (m['cita_estado'] == 'vencida') 'Cita vencida',
    if (m['cita_estado'] == 'en_riesgo') 'Cita en riesgo',
  ].join(' · ');
}

/// Lo que le falta a un movimiento para salir de LAYOUT PENDING / despacharse:
/// caja, tracto y operador (en B1 también el segundo). Trompos no llevan caja;
/// transfer externo no lleva tracto ni operador de STX.
List<String> faltantesDe(Map m) {
  final tipo = '${m['tipo']}';
  if (tipo == 'recepcion_externo' || tipo == 'entrega_externo') {
    return [if (texto(m['caja']).isEmpty) 'caja'];
  }
  return [
    if (tipo != 'trompo' && texto(m['caja']).isEmpty) 'caja',
    if (m['unidad_id'] == null && texto(m['unidad']).isEmpty) 'tracto',
    if (m['operador_id'] == null && texto(m['operador']).isEmpty) 'operador',
  ];
}

/// Pregunta "¿Seguro?" antes de un cambio. Devuelve true si confirma.
Future<bool> confirmar(BuildContext context, {required String titulo, required String mensaje, String boton = 'Sí'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(titulo),
      content: Text(mensaje),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(boton)),
      ],
    ),
  );
  return r == true;
}
