import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'cola.dart';

/// Elemento de un catálogo (cliente, empresa, operador).
class ItemCatalogo {
  final String id;
  final String nombre;
  final String? empresaId; // solo operadores

  const ItemCatalogo(this.id, this.nombre, {this.empresaId});

  factory ItemCatalogo.desdeMapa(Map<String, dynamic> m) =>
      ItemCatalogo(m['id'] as String, m['nombre'] as String, empresaId: m['empresa_id'] as String?);
}

class CatalogoCaseta {
  final List<Map<String, dynamic>> lineas;
  final List<Map<String, dynamic>> operadores;
  final List<Map<String, dynamic>> unidades;
  const CatalogoCaseta(this.lineas, this.operadores, this.unidades);
  static const vacio = CatalogoCaseta([], [], []);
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
  final String situacion; // disponible | en_operacion | retenida
  final String? empresa;
  final DateTime? fechaIngreso;
  final String? registradoPor;
  // Fallas con las que entró (inspección e intercambio)
  final int anomaliasEntrada;
  final String? detalleAnomalias;
  final String? autorizoEntrada;
  final String? motivoAutorizacion;
  final String? danosEntrada;
  final String? posicion; // fila/cajón en patio
  // OT de taller mientras está dentro (solicitud, en taller, rechazada o cancelada)
  final String? otFolio;
  final String? otEstado;
  final String? otMotivo;

  bool get otPendiente => otEstado == 'solicitud';
  bool get otRechazada => otEstado == 'rechazada' || otEstado == 'cancelada';
  bool get otEnTaller => otEstado != null && !otPendiente && !otRechazada;

  bool get tieneFallas => anomaliasEntrada > 0 || (danosEntrada?.isNotEmpty ?? false);

  const UnidadDentro({
    required this.id,
    required this.tipo,
    required this.numero,
    required this.ubicacion,
    this.situacion = 'disponible',
    this.condicion,
    this.cliente,
    this.empresa,
    this.fechaIngreso,
    this.registradoPor,
    this.anomaliasEntrada = 0,
    this.detalleAnomalias,
    this.autorizoEntrada,
    this.motivoAutorizacion,
    this.danosEntrada,
    this.posicion,
    this.otFolio,
    this.otEstado,
    this.otMotivo,
  });

  factory UnidadDentro.desdeMapa(Map<String, dynamic> m) => UnidadDentro(
        id: m['id'] as String,
        tipo: m['tipo'] as String,
        numero: m['numero'] as String,
        ubicacion: m['ubicacion'] as String,
        condicion: m['condicion'] as String?,
        cliente: m['cliente'] as String?,
        empresa: m['empresa'] as String?,
        situacion: m['situacion'] as String? ?? 'disponible',
        registradoPor: m['registrado_por'] as String?,
        anomaliasEntrada: (m['anomalias_entrada'] as num?)?.toInt() ?? 0,
        detalleAnomalias: m['detalle_anomalias_entrada'] as String?,
        autorizoEntrada: m['autorizo_entrada'] as String?,
        motivoAutorizacion: m['motivo_autorizacion'] as String?,
        danosEntrada: m['danos_entrada'] as String?,
        posicion: m['posicion'] as String?,
        otFolio: m['ot_folio'] as String?,
        otEstado: m['ot_estado'] as String?,
        otMotivo: m['ot_motivo'] as String?,
        fechaIngreso: m['fecha_ingreso'] == null ? null : DateTime.parse(m['fecha_ingreso'] as String),
      );
}

/// Movimiento que requiere atención del despachador (vista v_pendientes).
class Pendiente {
  final String id;
  final String estado; // pendiente_autorizacion | conflicto
  final String tipoMovimiento;
  final String? tipoOperacion;
  final String? caja;
  final String? tractocamion;
  final String? motivoConflicto;
  final DateTime fecha;
  final String? registradoPor;
  final bool tieneAnomalia;
  final String? motivoRetencion;
  final String? anomaliaSello;

  const Pendiente({
    required this.id,
    required this.estado,
    required this.tipoMovimiento,
    required this.fecha,
    required this.tieneAnomalia,
    this.tipoOperacion,
    this.caja,
    this.tractocamion,
    this.motivoConflicto,
    this.registradoPor,
    this.motivoRetencion,
    this.anomaliaSello,
  });

  factory Pendiente.desdeMapa(Map<String, dynamic> m) => Pendiente(
        id: m['id'] as String,
        estado: m['estado'] as String,
        tipoMovimiento: m['tipo_movimiento'] as String,
        tipoOperacion: m['tipo_operacion'] as String?,
        caja: m['caja'] as String?,
        tractocamion: m['tractocamion'] as String?,
        motivoConflicto: m['motivo_conflicto'] as String?,
        fecha: DateTime.parse(m['fecha_local'] as String),
        registradoPor: m['registrado_por'] as String?,
        tieneAnomalia: m['tiene_anomalia'] as bool? ?? false,
        motivoRetencion: m['motivo_retencion'] as String?,
        anomaliaSello: m['anomalia_sello'] as String?,
      );

  String get unidades => [if (caja != null) 'Caja $caja', if (tractocamion != null) 'Tracto $tractocamion'].join(' · ');
}

/// Punto de inspección con anomalía.
class AnomaliaPunto {
  final String elemento;
  final int orden;
  final String descripcion;
  final String? observaciones;
  const AnomaliaPunto(this.elemento, this.orden, this.descripcion, this.observaciones);
}

/// Persona o vehículo particular dentro de STX (vista v_personas_dentro).
class PersonaDentro {
  final String entradaId;
  final String tipo; // empleado | visitante | vehiculo_particular
  final String nombre;
  final String? empresa;
  final List<String> acompanantes;
  final DateTime horaEntrada;
  final String? empleadoId;

  const PersonaDentro({
    required this.entradaId,
    required this.tipo,
    required this.nombre,
    required this.horaEntrada,
    this.empresa,
    this.acompanantes = const [],
    this.empleadoId,
  });

  factory PersonaDentro.desdeMapa(Map<String, dynamic> m) => PersonaDentro(
        entradaId: m['entrada_id'] as String,
        tipo: m['tipo'] as String,
        nombre: m['nombre'] as String? ?? '',
        empresa: m['empresa'] as String?,
        acompanantes: ((m['acompanantes'] as List?) ?? const []).cast<String>(),
        horaEntrada: DateTime.parse(m['hora_entrada'] as String),
        empleadoId: m['empleado_id'] as String?,
      );
}

class Empleado {
  final String id;
  final String nombre;
  final String? numero;
  final String? departamento;
  const Empleado(this.id, this.nombre, this.numero, this.departamento);

  factory Empleado.desdeMapa(Map<String, dynamic> m) => Empleado(
      m['id'] as String, m['nombre'] as String, m['numero_empleado'] as String?, m['departamento'] as String?);
}

/// Resultado devuelto por las funciones del servidor.
class ResultadoRegistro {
  final String estado; // confirmado | pendiente_autorizacion | conflicto
  final String? motivoConflicto;
  final bool duplicado;
  final int? folioIntercambio;
  final String? motivoRetencion; // salida de unidad retenida o en taller

  const ResultadoRegistro(this.estado, this.motivoConflicto, this.duplicado, this.folioIntercambio,
      [this.motivoRetencion]);

  factory ResultadoRegistro.desdeMapa(Map<String, dynamic> m) => ResultadoRegistro(
        m['estado'] as String? ?? 'confirmado',
        m['motivo_conflicto'] as String?,
        m['duplicado'] as bool? ?? false,
        (m['folio_intercambio'] as num?)?.toInt(),
        m['motivo_retencion'] as String?,
      );
}

/// Acceso a Supabase. Las escrituras de operación van por funciones RPC.
class Repositorio {
  SupabaseClient get _db => Supabase.instance.client;

  /// Consulta en línea y guarda copia local; sin señal usa la copia.
  Future<List<Map<String, dynamic>>> _filas(String clave, Future<List<Map<String, dynamic>>> Function() q) =>
      CacheLocal.enLineaOLocal<List<Map<String, dynamic>>>(
        clave,
        q,
        aJson: (r) => r,
        desdeJson: (j) => [for (final m in j as List) Map<String, dynamic>.from(m as Map)],
      );

  /// Listas de caseta: líneas elegidas por el administrador, operadores y unidades que registró taller.
  Future<CatalogoCaseta> catalogoCaseta() async {
    final m = await CacheLocal.enLineaOLocal<Map<String, dynamic>>(
      'catalogo_caseta',
      () async => Map<String, dynamic>.from(await _db.rpc('catalogo_caseta') as Map),
      aJson: (r) => r,
      desdeJson: (j) => Map<String, dynamic>.from(j as Map),
    );
    List<Map<String, dynamic>> l(String k) => [for (final x in (m[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    return CatalogoCaseta(l('lineas'), l('operadores'), l('unidades'));
  }

  Future<List<ItemCatalogo>> catalogo(Catalogo c) async {
    final columnas = c == Catalogo.operadores ? 'id, nombre, empresa_id' : 'id, nombre';
    final filas = await _filas('catalogo_${c.tabla}',
        () async => await _db.from(c.tabla).select(columnas).eq('activo', true).order('nombre'));
    return filas.map(ItemCatalogo.desdeMapa).toList();
  }

  Future<ItemCatalogo> agregarACatalogo(Catalogo c, String nombre, {String? empresaId}) async {
    final datos = <String, dynamic>{'nombre': nombre.trim()};
    if (c == Catalogo.operadores && empresaId != null) datos['empresa_id'] = empresaId;
    final fila = await _db.from(c.tabla).insert(datos).select().single();
    return ItemCatalogo.desdeMapa(fila);
  }

  Future<List<PuntoPlantilla>> puntosPlantilla(String codigo) async {
    final filas = await _filas(
        'plantilla_$codigo',
        () async => await _db
            .from('plantilla_puntos')
            .select('orden, descripcion, plantillas_inspeccion!inner(codigo)')
            .eq('plantillas_inspeccion.codigo', codigo)
            .order('orden'));
    return filas.map((m) => PuntoPlantilla(m['orden'] as int, m['descripcion'] as String)).toList();
  }

  Future<List<UnidadDentro>> unidadesDentro() async {
    final filas = await _filas('unidades_dentro', () async {
      final r = await _db.from('v_unidades').select().neq('ubicacion', 'fuera').order('numero');
      // OT de cada unidad (si la base aún no tiene la función, se omite)
      try {
        final ots = {
          for (final o in (await _db.rpc('taller_en_patio') as List? ?? const []))
            (o as Map)['unidad_id'] as String: o,
        };
        return [
          for (final m in r)
            {
              ...m,
              if (ots[m['id']] case final o?) ...{'ot_folio': o['ot'], 'ot_estado': o['estado'], 'ot_motivo': o['motivo']},
            },
        ];
      } catch (_) {
        return r;
      }
    });
    return filas.map(UnidadDentro.desdeMapa).toList();
  }

  /// Unidades que taller no deja salir (retenidas por diésel o con OT abierta): unidad_id → motivo.
  Future<Map<String, String>> retencionesTaller() async {
    final filas = await _filas('bloqueos_salida', () async => [
          for (final m in (await _db.rpc('bloqueos_salida') as List)) Map<String, dynamic>.from(m as Map)
        ]);
    return {for (final f in filas) '${f['unidad_id']}': '${f['motivo']}'};
  }

  /// Si la unidad es de STX y su OT abierta (si tiene): propia, ot_id, ot, ot_estado, ot_falla, operador.
  Future<Map<String, dynamic>> tallerDeUnidad(String unidadId) async =>
      Map<String, dynamic>.from(await _db.rpc('taller_de_unidad', params: {'p_unidad': unidadId}) as Map? ?? const {});

  /// Pide a taller una OT para una unidad de STX (taller la acepta o la rechaza).
  Future<Map<String, dynamic>> solicitarOt(Map<String, dynamic> p) async =>
      Map<String, dynamic>.from(await _db.rpc('solicitar_ot', params: {'p': p}) as Map);

  /// Manda una notificación de prueba a los teléfonos de este usuario.
  Future<void> probarPush() => _db.rpc('probar_push');

  /// Diagnóstico de notificaciones de este usuario.
  Future<Map<String, dynamic>> estadoPush() async =>
      Map<String, dynamic>.from(await _db.rpc('estado_push') as Map? ?? const {});

  /// Fila/cajón de una unidad en patio (vacío = sin ubicación).
  Future<void> asignarPosicion(String unidadId, String posicion) =>
      _db.rpc('asignar_posicion', params: {'p_unidad': unidadId, 'p_posicion': posicion});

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

  // --------------------------------------------------------------- Pendientes
  Future<List<Pendiente>> pendientes() async {
    final filas = await _db.from('v_pendientes').select().order('fecha_local');
    return filas.map(Pendiente.desdeMapa).toList();
  }

  Future<List<AnomaliaPunto>> anomaliasDe(String movimientoId) async {
    final filas = await _db
        .from('inspecciones')
        .select('elemento, inspeccion_puntos(resultado, observaciones, plantilla_puntos(orden, descripcion))')
        .eq('movimiento_id', movimientoId);
    final lista = <AnomaliaPunto>[];
    for (final i in filas) {
      for (final p in (i['inspeccion_puntos'] as List).cast<Map<String, dynamic>>()) {
        if (p['resultado'] != 'anomalia') continue;
        final pp = p['plantilla_puntos'] as Map<String, dynamic>;
        lista.add(AnomaliaPunto(i['elemento'] as String, pp['orden'] as int, pp['descripcion'] as String,
            p['observaciones'] as String?));
      }
    }
    lista.sort((a, b) => a.elemento == b.elemento ? a.orden.compareTo(b.orden) : b.elemento.compareTo(a.elemento));
    return lista;
  }

  Future<void> autorizar(String movimientoId, String motivo, {bool? enviarTaller}) =>
      _db.rpc('autorizar_movimiento', params: {
        'p_movimiento': movimientoId,
        'p_motivo': motivo,
        'p_enviar_taller': ?enviarTaller,
      });

  /// Fallas que caseta anotó (para preguntar si va a taller al autorizar). Null si no hay.
  Future<String?> fallasDeMovimiento(String movimientoId) async {
    try {
      return await _db.rpc('fallas_de_movimiento', params: {'p_mov': movimientoId}) as String?;
    } catch (_) {
      return null; // base sin actualizar
    }
  }

  Future<void> rechazar(String movimientoId, String motivo) =>
      _db.rpc('rechazar_movimiento', params: {'p_movimiento': movimientoId, 'p_motivo': motivo});

  Future<String> resolverConflicto(String movimientoId, String accion, String motivo) async {
    final r = await _db.rpc('resolver_conflicto',
        params: {'p_movimiento': movimientoId, 'p_accion': accion, 'p_motivo': motivo});
    return (r as Map)['estado'] as String;
  }

  // --------------------------------------------------------------- Accesos
  Future<List<PersonaDentro>> personasDentro() async {
    final filas = await _filas('personas_dentro',
        () async => await _db.from('v_personas_dentro').select().order('hora_entrada', ascending: false));
    return filas.map(PersonaDentro.desdeMapa).toList();
  }

  Future<List<Empleado>> empleados() async {
    final filas = await _filas('empleados', () async => await _db.from('empleados').select().eq('activo', true).order('nombre'));
    return filas.map(Empleado.desdeMapa).toList();
  }

  Future<void> agregarEmpleado(String nombre, {String? numero, String? departamento}) =>
      _db.from('empleados').insert({
        'nombre': nombre.trim(),
        if (numero != null && numero.trim().isNotEmpty) 'numero_empleado': numero.trim(),
        if (departamento != null && departamento.trim().isNotEmpty) 'departamento': departamento.trim(),
      });

  Future<void> registrarAcceso(Map<String, dynamic> payload) =>
      _db.rpc('registrar_acceso', params: {'p': payload});

  /// Si la caseta está bloqueada, el id de la entrada/salida que espera autorización.
  Future<String?> movimientoBloqueante() async {
    final cfg = await _db.from('configuracion').select('valor').eq('clave', 'bloqueo_pendientes').maybeSingle();
    if ((cfg?['valor'] as Map?)?['activo'] == false) return null;
    final lista = await _db.rpc('unidades_en_espera') as List;
    for (final m in lista) {
      if ((m as Map)['estado'] == 'pendiente_autorizacion') return m['id'] as String;
    }
    return null;
  }

  // --------------------------------------------------------------- Configuración e historial
  Future<int> diasAlerta() async {
    final f = await _db.from('configuracion').select('valor').eq('clave', 'dias_alerta_patio').maybeSingle();
    return (f?['valor'] as num?)?.toInt() ?? 7;
  }

  Future<void> cambiarDiasAlerta(int dias) async {
    final r = await _db.from('configuracion').update({'valor': dias}).eq('clave', 'dias_alerta_patio').select();
    if (r.isEmpty) throw Exception('Solo el administrador puede cambiar este valor');
  }

  Future<List<Map<String, dynamic>>> historial(String numero) async {
    final r = await _db.rpc('historial_unidad', params: {'p_numero': numero});
    return (r as List).map((m) => Map<String, dynamic>.from(m as Map)).toList();
  }

  // --------------------------------------------------------------- Patio
  Future<ResultadoRegistro> registrarCambio(Map<String, dynamic> payload) async {
    final r = await _db.rpc('registrar_cambio', params: {'p': payload});
    return ResultadoRegistro.desdeMapa(Map<String, dynamic>.from(r as Map));
  }

  /// Intercambio abierto de una caja específica (elegida de la lista).
  Future<({int folio, Map<String, dynamic>? entrada})?> intercambioAbiertoUnidad(String cajaId) async {
    final r = await _db.rpc('intercambio_abierto_unidad', params: {'p_caja': cajaId});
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
  if (e is PostgrestException) {
    if (e.message.contains('empleados_numero_uq')) return 'Ya existe un empleado con ese número.';
    if (e.code == '23505') return 'Ese registro ya existe.';
    return e.message;
  }
  if (e is AuthException) return e.message;
  final texto = e.toString();
  if (texto.contains('SocketException') || texto.contains('Failed host lookup') ||
      texto.contains('ClientException')) {
    return 'Sin conexión con el servidor. Revisa tu Internet e intenta de nuevo.';
  }
  return texto;
}
