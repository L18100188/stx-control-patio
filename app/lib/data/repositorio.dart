import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Elemento de un catálogo (cliente, empresa, operador).
class ItemCatalogo {
  final String id;
  final String nombre;
  final String? empresaId; // solo operadores

  const ItemCatalogo(this.id, this.nombre, {this.empresaId});

  factory ItemCatalogo.desdeMapa(Map<String, dynamic> m) =>
      ItemCatalogo(m['id'] as String, m['nombre'] as String, empresaId: m['empresa_id'] as String?);
}

/// Catálogos que caseta puede consultar y ampliar.
enum Catalogo {
  clientes('clientes', 'Cliente'),
  empresas('empresas', 'Empresa transportista'),
  operadores('operadores', 'Operador');

  final String tabla;
  final String etiqueta;
  const Catalogo(this.tabla, this.etiqueta);
}

class PuntoPlantilla {
  final int orden;
  final String descripcion;
  const PuntoPlantilla(this.orden, this.descripcion);
}

/// Unidad que está dentro de STX (para elegir en una salida).
class UnidadDentro {
  final String id;
  final String tipo; // caja | tractocamion
  final String numero;
  final String? condicion;
  final String? cliente;
  final String ubicacion;
  final DateTime? fechaIngreso;

  const UnidadDentro({
    required this.id,
    required this.tipo,
    required this.numero,
    required this.ubicacion,
    this.condicion,
    this.cliente,
    this.fechaIngreso,
  });

  factory UnidadDentro.desdeMapa(Map<String, dynamic> m) => UnidadDentro(
        id: m['id'] as String,
        tipo: m['tipo'] as String,
        numero: m['numero'] as String,
        ubicacion: m['ubicacion'] as String,
        condicion: m['condicion'] as String?,
        cliente: m['cliente'] as String?,
        fechaIngreso: m['fecha_ingreso'] == null ? null : DateTime.parse(m['fecha_ingreso'] as String),
      );
}

/// Resultado devuelto por las funciones del servidor.
class ResultadoRegistro {
  final String estado; // confirmado | pendiente_autorizacion | conflicto
  final String? motivoConflicto;
  final bool duplicado;
  final int? folioIntercambio;

  const ResultadoRegistro(this.estado, this.motivoConflicto, this.duplicado, this.folioIntercambio);

  factory ResultadoRegistro.desdeMapa(Map<String, dynamic> m) => ResultadoRegistro(
        m['estado'] as String? ?? 'confirmado',
        m['motivo_conflicto'] as String?,
        m['duplicado'] as bool? ?? false,
        (m['folio_intercambio'] as num?)?.toInt(),
      );
}

/// Acceso a Supabase. Las escrituras de operación van por funciones RPC.
class Repositorio {
  SupabaseClient get _db => Supabase.instance.client;

  Future<List<ItemCatalogo>> catalogo(Catalogo c) async {
    final columnas = c == Catalogo.operadores ? 'id, nombre, empresa_id' : 'id, nombre';
    final filas = await _db.from(c.tabla).select(columnas).eq('activo', true).order('nombre');
    return filas.map(ItemCatalogo.desdeMapa).toList();
  }

  Future<ItemCatalogo> agregarACatalogo(Catalogo c, String nombre, {String? empresaId}) async {
    final datos = <String, dynamic>{'nombre': nombre.trim()};
    if (c == Catalogo.operadores && empresaId != null) datos['empresa_id'] = empresaId;
    final fila = await _db.from(c.tabla).insert(datos).select().single();
    return ItemCatalogo.desdeMapa(fila);
  }

  Future<List<PuntoPlantilla>> puntosPlantilla(String codigo) async {
    final filas = await _db
        .from('plantilla_puntos')
        .select('orden, descripcion, plantillas_inspeccion!inner(codigo)')
        .eq('plantillas_inspeccion.codigo', codigo)
        .order('orden');
    return filas.map((m) => PuntoPlantilla(m['orden'] as int, m['descripcion'] as String)).toList();
  }

  Future<List<UnidadDentro>> unidadesDentro() async {
    final filas = await _db.from('v_unidades').select().neq('ubicacion', 'fuera').order('numero');
    return filas.map(UnidadDentro.desdeMapa).toList();
  }

  /// Sube la firma (PNG) y devuelve su ruta en Storage.
  Future<String> subirFirma(String movimientoId, String firmante, Uint8List png) async {
    final ruta = 'firmas/$movimientoId/$firmante.png';
    await _db.storage.from('evidencias').uploadBinary(
          ruta,
          png,
          fileOptions: const FileOptions(contentType: 'image/png', upsert: true),
        );
    return ruta;
  }

  /// Intercambio abierto de una caja (folio y datos de su entrada), o null.
  Future<({int folio, Map<String, dynamic>? entrada})?> intercambioAbierto(String numeroCaja) async {
    final r = await _db.rpc('intercambio_abierto', params: {'p_caja_numero': numeroCaja});
    if (r == null) return null;
    final m = Map<String, dynamic>.from(r as Map);
    return (
      folio: (m['folio'] as num).toInt(),
      entrada: m['datos_entrada'] == null ? null : Map<String, dynamic>.from(m['datos_entrada'] as Map),
    );
  }

  Future<ResultadoRegistro> registrarMovimiento(Map<String, dynamic> payload) async {
    final r = await _db.rpc('registrar_movimiento', params: {'p': payload});
    return ResultadoRegistro.desdeMapa(Map<String, dynamic>.from(r as Map));
  }
}

/// Mensaje entendible a partir de un error de Supabase.
String mensajeDeError(Object e) {
  if (e is PostgrestException) return e.message;
  if (e is AuthException) return e.message;
  final texto = e.toString();
  if (texto.contains('SocketException') || texto.contains('Failed host lookup') ||
      texto.contains('ClientException')) {
    return 'Sin conexión con el servidor. Revisa tu Internet e intenta de nuevo.';
  }
  return texto;
}
