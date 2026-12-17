import 'package:supabase_flutter/supabase_flutter.dart';

typedef Fila = Map<String, dynamic>;

/// Acceso a los datos del módulo de taller. Todo cambio pasa por funciones
/// del servidor que validan permisos y dejan auditoría.
class DatosTaller {
  static SupabaseClient get _db => Supabase.instance.client;

  static List<Fila> _lista(dynamic r) => [for (final m in r as List) Map<String, dynamic>.from(m as Map)];

  // Unidades
  static Future<List<Fila>> unidades() async =>
      _lista(await _db.from('v_unidades_propias').select().order('tipo', ascending: false).order('numero'));

  static Future<Fila?> unidad(String id) async {
    final r = await _db.from('v_unidades_propias').select().eq('id', id).maybeSingle();
    return r == null ? null : Map<String, dynamic>.from(r);
  }

  /// Datos completos de la tabla (incluye los que no están en la vista).
  static Future<Fila> unidadCompleta(String id) async =>
      Map<String, dynamic>.from(await _db.from('unidades').select().eq('id', id).single());

  static Future<String> guardarUnidad(Fila p) async => await _db.rpc('guardar_unidad', params: {'p': p}) as String;

  static Future<void> bajaUnidad(String id, String motivo) =>
      _db.rpc('baja_unidad', params: {'p_id': id, 'p_motivo': motivo});

  static Future<void> reactivarUnidad(String id) => _db.rpc('reactivar_unidad', params: {'p_id': id});

  // Documentos
  static Future<List<Fila>> documentos(String unidadId) async =>
      _lista(await _db.from('v_documentos_unidad').select().eq('unidad_id', unidadId).order('vence'));

  static Future<String> guardarDocumento(Fila p) async =>
      await _db.rpc('guardar_documento', params: {'p': p}) as String;

  static Future<void> borrarDocumento(String id) => _db.rpc('borrar_documento', params: {'p_id': id});

  // Operadores
  static Future<List<Fila>> operadores() async =>
      _lista(await _db.from('v_operadores_propios').select().order('nombre'));

  static Future<Fila> operadorCompleto(String id) async => Map<String, dynamic>.from(await _db
      .from('operadores')
      .select('id, nombre, numero_empleado, telefono, licencia, licencia_vence, activo')
      .eq('id', id)
      .single());

  static Future<String> guardarOperador(Fila p) async =>
      await _db.rpc('guardar_operador', params: {'p': p}) as String;

  static Future<void> bajaOperador(String id, String motivo) =>
      _db.rpc('baja_operador', params: {'p_id': id, 'p_motivo': motivo});

  static Future<void> reactivarOperador(String id) => _db.rpc('reactivar_operador', params: {'p_id': id});

  // Proveedores
  static Future<List<Fila>> proveedores() async => _lista(await _db.from('proveedores').select().order('nombre'));

  static Future<String> guardarProveedor(Fila p) async =>
      await _db.rpc('guardar_proveedor', params: {'p': p}) as String;

  // Ajustes
  static Future<Fila> ajustes() async => Map<String, dynamic>.from(await _db.rpc('ajustes_taller') as Map);

  static Future<void> guardarAjustes(Fila p) => _db.rpc('guardar_ajustes_taller', params: {'p': p});

  static Future<List<Fila>> empresas() async =>
      _lista(await _db.from('empresas').select('id, nombre').eq('activo', true).order('nombre'));
}

const tiposDocumento = {
  'tarjeta_circulacion': 'Tarjeta de circulación',
  'verificacion_contaminantes': 'Verificación de contaminantes',
  'verificacion_fisicomecanica': 'Verificación físico-mecánica',
  'poliza_seguro': 'Póliza de seguro',
  'permiso_sct': 'Permiso SCT',
  'otro': 'Otro',
};

String fechaCorta(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  const meses = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  return '${d.day} ${meses[d.month - 1]} ${d.year}';
}

String fechaIso(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String miles(num? n) {
  if (n == null) return '—';
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}
