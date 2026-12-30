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

  Future<void> guardarJornada(String operador, DateTime fecha, String? estado, {String? nota}) => _db.rpc(
      'ops_guardar_jornada',
      params: {'p_operador': operador, 'p_fecha': fechaIso(fecha), 'p_estado': estado, 'p_nota': nota});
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
};

IconData iconoTipo(String? t) => switch (t) {
      'cruce_transfer' => Icons.swap_horiz,
      'cruce_b1' => Icons.flag_outlined,
      'colocacion' => Icons.warehouse_outlined,
      'trompo' => Icons.local_shipping_outlined,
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
