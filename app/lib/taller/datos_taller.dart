import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/imagenes.dart';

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

  static Future<void> bajaUnidad(String id, String motivo, {String tipo = 'otro', DateTime? fecha}) =>
      _db.rpc('baja_unidad', params: {
        'p_id': id,
        'p_motivo': motivo,
        'p_tipo': tipo,
        if (fecha != null) 'p_fecha': fechaIso(fecha),
      });

  // ---- Preventivo (Fase 3) ----
  static Future<Fila> _rpcFila(String fn, [Map<String, dynamic>? p]) async =>
      Map<String, dynamic>.from(await _db.rpc(fn, params: p) as Map);

  static Future<Fila> serviciosPreventivos() => _rpcFila('servicios_preventivos_lista');
  static Future<void> guardarServicioPreventivo(Fila p) => _db.rpc('guardar_servicio_preventivo', params: {'p': p});
  static Future<void> guardarAvisoPreventivo(num km, int dias) =>
      _db.rpc('guardar_aviso_preventivo', params: {'p_km': km, 'p_dias': dias});
  static Future<void> registrarServicioHecho(String unidad, String servicio, num? km, DateTime fecha) =>
      _db.rpc('registrar_servicio_hecho',
          params: {'p_unidad': unidad, 'p_servicio': servicio, 'p_km': km, 'p_fecha': fechaIso(fecha)});
  static Future<void> aplicaServicio(String unidad, String servicio, bool aplica) =>
      _db.rpc('aplica_servicio', params: {'p_unidad': unidad, 'p_servicio': servicio, 'p_aplica': aplica});
  static Future<void> iniciarPreventivo(String unidad) => _db.rpc('iniciar_preventivo', params: {'p_unidad': unidad});
  static Future<String> otPreventiva(String unidad, List<String> servicios, num? km) async =>
      await _db.rpc('ot_preventiva', params: {
        'p': {'unidad_id': unidad, 'servicios': servicios, 'km': ?km},
      }) as String;
  static Future<List<Fila>> preventivoUnidades() async => _lista(await _db.rpc('preventivo_unidades'));
  static Future<Fila> registrarRevisionLlantas(Fila p) => _rpcFila('registrar_revision_llantas', {'p': p});
  static Future<Fila> preventivoDeUnidad(String id) => _rpcFila('preventivo_de_unidad', {'p_unidad': id});
  static Future<Fila> reportePreventivo(DateTime d, DateTime h) =>
      _rpcFila('reporte_preventivo', {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)});

  // ---- Inventario de refacciones (Fase 4) ----
  static Future<List<Fila>> inventario() async => _lista(await _db.rpc('inventario_lista'));
  static Future<String> guardarRefaccion(Fila p) async => await _db.rpc('guardar_refaccion', params: {'p': p}) as String;
  static Future<void> entradaRefaccion(Fila p) => _db.rpc('entrada_refaccion', params: {'p': p});
  static Future<void> salidaRefaccion(Fila p) => _db.rpc('salida_refaccion', params: {'p': p});
  static Future<void> devolverRefaccion(Fila p) => _db.rpc('devolver_refaccion', params: {'p': p});
  static Future<void> ajustarRefaccion(String id, num contado, String motivo) =>
      _db.rpc('ajustar_refaccion', params: {'p_id': id, 'p_contado': contado, 'p_motivo': motivo});
  static Future<List<Fila>> kardex(String id) async => _lista(await _db.rpc('kardex_refaccion', params: {'p_id': id}));
  static Future<Fila> refaccionesDeOt(String ot) => _rpcFila('refacciones_de_ot', {'p_ot': ot});
  static Future<Fila> reporteInventario(DateTime d, DateTime h) =>
      _rpcFila('reporte_inventario', {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)});

  static Future<String> entradaCompra(Fila p) async => await _db.rpc('entrada_compra', params: {'p': p}) as String;
  static Future<List<Fila>> sugerirRefacciones(String? proveedor, List conceptos, {num tipoCambio = 1}) async => [
        for (final m in (await _db.rpc('sugerir_refacciones',
                params: {'p_proveedor': proveedor, 'p_conceptos': conceptos, 'p_tipo_cambio': tipoCambio}) as List? ?? const []))
          Map<String, dynamic>.from(m as Map)
      ];
  static Future<Fila> almacenDeFactura(String documento) => _rpcFila('almacen_de_factura', {'p_documento': documento});
  static Future<String> facturaAlAlmacen(Fila p) async => await _db.rpc('factura_al_almacen', params: {'p': p}) as String;
  static Future<void> regresarDelAlmacen(String documento, int concepto) =>
      _db.rpc('regresar_del_almacen', params: {'p_documento': documento, 'p_concepto': concepto});
  static Future<String> salidaVale(Fila p) async => await _db.rpc('salida_vale', params: {'p': p}) as String;
  static Future<Fila> conteoInventario(Fila p) => _rpcFila('conteo_inventario', {'p': p});
  static Future<Fila> panelInventario() => _rpcFila('panel_inventario');
  static Future<List<Fila>> movimientosInventario(DateTime d, DateTime h) async =>
      _lista(await _db.rpc('movimientos_inventario', params: {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)}));

  /// OT abiertas o terminadas a las que se les pueden dar refacciones.
  static Future<List<Fila>> otsParaRefacciones() async => _lista(await _db
      .from('v_ordenes_trabajo')
      .select('id, folio_texto, estado, unidad_numero, unidad_tipo')
      .not('estado', 'in', '(solicitud,rechazada,cancelada,liberada)')
      .order('creado_en', ascending: false)
      .limit(100));

  /// Panel de taller: cifras, lo urgente y las unidades en taller.
  static Future<Fila> costoPorUnidad(DateTime desde, DateTime hasta) =>
      _rpcFila('costo_por_unidad', {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta)});
  static Future<Fila> panelTaller() async => Map<String, dynamic>.from(await _db.rpc('panel_taller') as Map);

  /// Unidades registradas con operador asignado y estado (taller, externo o libre).
  static Future<List<Fila>> flotaTaller() async => _lista(await _db.rpc('flota_taller'));

  /// Reporte de diésel del periodo: resumen, pipas, rellenos, unidades, operadores y por día.
  static Future<Fila> reporteDieselPeriodo(DateTime d, DateTime h) async => Map<String, dynamic>.from(
      await _db.rpc('reporte_diesel', params: {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)}) as Map);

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
      .select('id, nombre, numero_empleado, telefono, licencia, licencia_vence, activo, tipo_operador, empresa_id, rfc, '
          'direccion, examen_medico_vence, visa, visa_vence, fast, fast_vence, gafete_anam, gafete_anam_vence')
      .eq('id', id)
      .single());

  static Future<String> guardarOperador(Fila p) async =>
      await _db.rpc('guardar_operador', params: {'p': p}) as String;

  static Future<void> bajaOperador(String id, String motivo) =>
      _db.rpc('baja_operador', params: {'p_id': id, 'p_motivo': motivo});

  static Future<void> reactivarOperador(String id) => _db.rpc('reactivar_operador', params: {'p_id': id});

  // Personal de taller (mecánicos sin usuario)
  static Future<List<Fila>> personal() async => _lista(await _db
      .from('personal_taller')
      .select('id, nombre, numero_empleado, especialidad, telefono, perfil_id, activo, baja_motivo')
      .order('nombre'));

  static Future<String> guardarPersonal(Fila p) async =>
      await _db.rpc('guardar_personal_taller', params: {'p': p}) as String;

  static Future<void> bajaPersonal(String id, String motivo) =>
      _db.rpc('baja_personal_taller', params: {'p_id': id, 'p_motivo': motivo});

  /// Usuarios de mecánico activos, para ligarlos a su registro (opcional).
  static Future<List<Fila>> usuariosMecanicos() async => _lista(
      await _db.from('perfiles').select('id, nombre').eq('rol', 'mecanico').eq('activo', true).order('nombre'));

  static Future<void> reactivarPersonal(String id) => _db.rpc('reactivar_personal_taller', params: {'p_id': id});

  // Proveedores
  static Future<List<Fila>> proveedores() async => _lista(await _db.from('proveedores').select().order('nombre'));

  static Future<String> guardarProveedor(Fila p) async =>
      await _db.rpc('guardar_proveedor', params: {'p': p}) as String;

  // Ajustes
  static Future<Fila> ajustes() async => Map<String, dynamic>.from(await _db.rpc('ajustes_taller') as Map);

  static Future<void> guardarAjustes(Fila p) => _db.rpc('guardar_ajustes_taller', params: {'p': p});

  // Órdenes de trabajo
  static const _cerradas = '(liberada,rechazada,cancelada)';

  static Future<List<Fila>> ordenes({required bool abiertas}) async {
    final q = _db.from('v_ordenes_trabajo').select();
    final f = abiertas ? q.not('estado', 'in', _cerradas) : q.filter('estado', 'in', _cerradas);
    return _lista(await f.order('folio', ascending: false).limit(abiertas ? 500 : 200));
  }

  /// La OT con su lista de fallas (`fallas`).
  static Future<Fila> orden(String id) async {
    final r = await Future.wait([
      _db.from('v_ordenes_trabajo').select().eq('id', id).single(),
      _db.from('ot_fallas').select().eq('ot_id', id).order('orden').then<Object>((v) => v).catchError((_) => <Object>[]),
    ]);
    return {...Map<String, dynamic>.from(r[0] as Map), 'fallas': _lista(r[1])};
  }

  static Future<int> fallasATareas(String ot, [String? falla]) async =>
      (await _db.rpc('fallas_a_tareas', params: {'p_ot': ot, 'p_falla': falla}) as num).toInt();

  static Future<List<Fila>> historialOt(String otId) async =>
      _lista(await _db.from('v_ot_historial').select().eq('ot_id', otId).order('en', ascending: false));

  static Future<String> crearOt(Fila p) async => await _db.rpc('crear_ot', params: {'p': p}) as String;
  static Future<String> editarOt(Fila p) async => await _db.rpc('editar_ot', params: {'p': p}) as String;
  static Future<String> pedirAutorizacion(String id) async =>
      await _db.rpc('pedir_autorizacion_ot', params: {'p_id': id}) as String;
  static Future<String> autorizarOt(String id, bool aprobar, String? motivo) async =>
      await _db.rpc('autorizar_ot', params: {'p_id': id, 'p_aprobar': aprobar, 'p_motivo': motivo}) as String;
  static Future<String> terminarOt(String id, num costoFinal, String? nota) async =>
      await _db.rpc('terminar_ot', params: {'p_id': id, 'p_costo_final': costoFinal, 'p_nota': nota}) as String;
  static Future<void> cambiarEstadoOt(String id, String estado, [String? nota]) =>
      _db.rpc('cambiar_estado_ot', params: {'p_id': id, 'p_estado': estado, 'p_nota': nota});
  static Future<void> liberarOt(String id, [String? nota]) =>
      _db.rpc('liberar_ot', params: {'p_id': id, 'p_nota': nota});
  static Future<void> cancelarOt(String id, String motivo) =>
      _db.rpc('cancelar_ot', params: {'p_id': id, 'p_motivo': motivo});

  // Tareas
  static const _tareasAbiertas = '(libre,asignada,en_curso,en_pausa,por_revisar)';

  static Future<List<Fila>> tareasDeOt(String otId) async =>
      _lista(await _db.from('v_tareas').select().eq('ot_id', otId).order('creada_en'));

  /// Todas las tareas sin cerrar (tablero de taller y pantalla del mecánico).
  static Future<List<Fila>> tareasAbiertas() async =>
      _lista(await _db.from('v_tareas').select().filter('estado', 'in', _tareasAbiertas));

  static Future<List<Fila>> mecanicos() async => _lista(await _db.from('v_mecanicos').select().order('nombre'));

  static Future<String> agregarTarea(Fila p) async => await _db.rpc('agregar_tarea', params: {'p': p}) as String;
  static Future<void> editarTarea(Fila p) => _db.rpc('editar_tarea', params: {'p': p});
  static Future<void> asignarTarea(String id, String? mecanico) =>
      _db.rpc('asignar_tarea', params: {'p_id': id, 'p_mecanico': mecanico});
  static Future<void> cancelarTarea(String id) => _db.rpc('cancelar_tarea', params: {'p_id': id});
  static Future<void> revisarTarea(String id, bool aprobar, [String? motivo]) =>
      _db.rpc('revisar_tarea', params: {'p_id': id, 'p_aprobar': aprobar, 'p_motivo': motivo});
  static Future<void> ordenarCola(String mecanico, List<String> tareas) =>
      _db.rpc('ordenar_cola', params: {'p_mecanico': mecanico, 'p_tareas': tareas});
  static Future<void> iniciarTarea(String id) => _db.rpc('iniciar_tarea', params: {'p_id': id});
  static Future<void> pausarTarea(String id, String motivo) =>
      _db.rpc('pausar_tarea', params: {'p_id': id, 'p_motivo': motivo});

  /// Usuario de mecánico (solo consulta): sus tareas, sin tiempos.
  static Future<(bool, List<Fila>)> misTareasMecanico() async {
    final r = Map<String, dynamic>.from(await _db.rpc('mis_tareas_mecanico') as Map);
    return (r['ligado'] == true, _lista(r['tareas'] as List? ?? const []));
  }

  /// Usuario de mecánico: órdenes abiertas, sin costos.
  static Future<List<Fila>> otAbiertasMecanico() async => _lista(await _db.rpc('ot_abiertas_mecanico') as List);

  // Diésel (Fase 2)
  static Future<List<Fila>> tractos() async => _lista(await _db
      .from('v_unidades_propias')
      .select('id, numero, km_actual, operador_id, operador_asignado, ubicacion, ot_abierta')
      .eq('tipo', 'tractocamion')
      .eq('activa', true)
      .order('numero'));

  static Future<List<Fila>> operadoresActivos() async =>
      _lista(await _db.from('v_operadores_propios').select('id, nombre, unidad_id, unidad_asignada').eq('activo', true).order('nombre'));

  static Future<Fila> datosCargaDiesel(String? unidadId) async =>
      Map<String, dynamic>.from(await _db.rpc('datos_carga_diesel', params: {'p_unidad': unidadId}) as Map);

  static Future<Fila> registrarCargaDiesel(Fila p) async =>
      Map<String, dynamic>.from(await _db.rpc('registrar_carga_diesel', params: {'p': p}) as Map);

  /// Sube fotos y firma de una carga a la carpeta diesel/ID/ de Storage.
  static Future<List<String>> subirImagenesDiesel(String id, List<(String, Uint8List, String)> archivos) async {
    final st = _db.storage.from('evidencias');
    final rutas = <String>[];
    for (final (nombre, bytes, tipo) in archivos) {
      final ruta = 'diesel/$id/$nombre.${tipo == 'image/png' ? 'png' : 'jpg'}';
      await st.uploadBinary(ruta, bytes, fileOptions: FileOptions(contentType: tipo));
      rutas.add(ruta);
    }
    return rutas;
  }

  static Future<String> urlImagen(String ruta) => _db.storage.from('evidencias').createSignedUrl(ruta, 600);

  static Future<List<Fila>> cargasDiesel({DateTime? desde, DateTime? hasta, bool soloPorRevisar = false}) async {
    var q = _db.from('v_diesel_cargas').select();
    if (desde != null) q = q.gte('creado_en', desde.toUtc().toIso8601String());
    if (hasta != null) q = q.lt('creado_en', hasta.toUtc().toIso8601String());
    if (soloPorRevisar) q = q.eq('por_revisar', true).isFilter('anulada_en', null);
    return _lista(await q.order('folio', ascending: false).limit(500));
  }

  static Future<void> revisarCargaDiesel(String id, String nota) =>
      _db.rpc('revisar_carga_diesel', params: {'p_id': id, 'p_nota': nota});


  static Future<List<Fila>> pipas() async =>
      _lista(await _db.from('v_diesel_pipas').select().order('fecha', ascending: false).limit(200));

  static Future<void> registrarPipa(Fila p) => _db.rpc('registrar_pipa', params: {'p': p});

  static Future<void> anularPipa(String id) => _db.rpc('anular_pipa', params: {'p_id': id});


  static Future<Fila> registrarMedicion(num litros, String nota) async => Map<String, dynamic>.from(
      await _db.rpc('registrar_medicion_tanque', params: {'p_litros': litros, 'p_nota': nota}) as Map);

  // ----- Cotizaciones, facturas y fotos de la OT -----
  static Future<Fila> documentosOt(String otId) async =>
      Map<String, dynamic>.from(await _db.rpc('documentos_ot', params: {'p_ot': otId}) as Map);

  static Future<Fila> leerCfdi(String xml) async =>
      Map<String, dynamic>.from(await _db.rpc('leer_cfdi', params: {'p_xml': xml}) as Map);

  static Future<Fila> agregarDocumentoOt(Fila p) async =>
      Map<String, dynamic>.from(await _db.rpc('agregar_documento_ot', params: {'p': p}) as Map);

  /// Sube un PDF o imagen al bucket privado 'taller' y regresa la ruta.
  /// Las imágenes se reducen (1600 px, JPG 70) y las fotos llevan además una miniatura.
  static Future<String> subirArchivoOt(String otId, String id, Uint8List bytes, String tipo, {bool foto = false}) async {
    if (tipo.startsWith('image/') && esImagen(bytes)) {
      final optimizada = optimizarImagen(bytes);
      if (!identical(optimizada, bytes)) {
        bytes = optimizada;
        tipo = 'image/jpeg';
      }
    }
    final ext = switch (tipo) {
      'application/pdf' => 'pdf',
      'image/png' => 'png',
      'image/webp' => 'webp',
      _ => 'jpg',
    };
    final ruta = 'ot/$otId/${foto ? 'fotos/' : ''}$id.$ext';
    final st = _db.storage.from('taller');
    await st.uploadBinary(ruta, bytes, fileOptions: FileOptions(contentType: tipo, cacheControl: '31536000'));
    if (foto) {
      final m = miniatura(bytes);
      if (m != null) {
        try {
          await st.uploadBinary(rutaMiniatura(ruta), m,
              fileOptions: const FileOptions(contentType: 'image/jpeg', cacheControl: '31536000'));
        } catch (_) {} // sin miniatura se muestra la foto completa
      }
    }
    return ruta;
  }

  // Ligas firmadas guardadas 50 min: al volver a abrir la OT no se generan
  // otras y el navegador o el teléfono reutiliza la imagen ya descargada.
  static final _ligas = <String, (String, DateTime)>{};

  static Future<String> urlArchivoOt(String ruta) async {
    final g = _ligas[ruta];
    if (g != null && g.$2.isAfter(DateTime.now())) return g.$1;
    final url = await _db.storage.from('taller').createSignedUrl(ruta, 3600);
    _ligas[ruta] = (url, DateTime.now().add(const Duration(minutes: 50)));
    return url;
  }

  static Future<Map<String, String>> urlsArchivosOt(List<String> rutas) async {
    final ahora = DateTime.now();
    final salida = <String, String>{
      for (final r in rutas)
        if (_ligas[r] case final g? when g.$2.isAfter(ahora)) r: g.$1,
    };
    final faltan = rutas.where((r) => !salida.containsKey(r)).toList();
    if (faltan.isEmpty) return salida;
    final r = await _db.storage.from('taller').createSignedUrlsResult(faltan, 3600);
    for (final u in r) {
      if (u is SignedUrlSuccess) {
        salida[u.path] = u.signedUrl;
        _ligas[u.path] = (u.signedUrl, ahora.add(const Duration(minutes: 50)));
      }
    }
    return salida;
  }

  /// Ligas de las miniaturas de las fotos (ruta de la foto → liga de su miniatura).
  /// Las fotos subidas antes de la 2.8 no tienen miniatura: se usa la foto.
  static Future<Map<String, String>> urlsMiniaturasOt(List<String> fotos) async {
    final mini = await urlsArchivosOt([for (final f in fotos) rutaMiniatura(f)]);
    final sinMini = [for (final f in fotos) if (!mini.containsKey(rutaMiniatura(f))) f];
    final completas = sinMini.isEmpty ? const <String, String>{} : await urlsArchivosOt(sinMini);
    return {for (final f in fotos) f: ?(mini[rutaMiniatura(f)] ?? completas[f])};
  }

  static Future<Fila> usoAlmacenamiento() async =>
      Map<String, dynamic>.from(await _db.rpc('uso_almacenamiento') as Map);

  /// Líneas (empresas transportistas) activas, para OT de otras líneas.
  static Future<List<Fila>> lineas() async =>
      _lista(await _db.from('empresas').select('id, nombre').eq('activo', true).order('nombre'));

  static Future<void> editarDocumentoOt(Fila p) => _db.rpc('editar_documento_ot', params: {'p': p});

  static Future<void> registrarCobroOt(String id, num monto, bool cobrada, String? nota) => _db.rpc('registrar_cobro_ot',
      params: {'p_id': id, 'p_monto': monto, 'p_cobrada': cobrada, 'p_nota': nota});

  static Future<List<Fila>> serviciosExternos(String desde, String hasta) async =>
      _lista(await _db.rpc('servicios_externos', params: {'p_desde': desde, 'p_hasta': hasta}) as List);

  static Future<num> elegirCotizacion(String id, bool elegida) async =>
      await _db.rpc('elegir_cotizacion', params: {'p_id': id, 'p_elegida': elegida}) as num;

  static Future<void> anularDocumentoOt(String id, String motivo) =>
      _db.rpc('anular_documento_ot', params: {'p_id': id, 'p_motivo': motivo});

  static Future<String?> xmlFactura(String id) async => await _db.rpc('xml_factura_ot', params: {'p_id': id}) as String?;

  static Future<List<Fila>> gastosTaller(String desde, String hasta, String tipo) async => _lista(
      await _db.rpc('gastos_taller', params: {'p_desde': desde, 'p_hasta': hasta, 'p_tipo': tipo}) as List);

  static Future<List<Fila>> retenciones({required bool activas}) async =>
      _lista(await _db.rpc('retenciones_taller_lista', params: {'p_activas': activas}) as List);

  static Future<void> liberarRetencion(String id, String nota) =>
      _db.rpc('liberar_retencion_taller', params: {'p_id': id, 'p_nota': nota});

  static Future<Fila> resumenTanque() async =>
      Map<String, dynamic>.from(await _db.rpc('resumen_tanque_diesel') as Map);

  static Future<List<Fila>> reporteDiesel(DateTime desde, DateTime hasta) async => _lista(await _db
      .rpc('reporte_diesel_unidades', params: {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta)}) as List);

  static String get miId => _db.auth.currentUser?.id ?? '';

  static Future<List<Fila>> clientes() async =>
      _lista(await _db.from('clientes').select('id, nombre').eq('activo', true).order('nombre'));

  /// Líneas del grupo (STX, MILLENNIAL, JIGSAW).
  static Future<List<Fila>> lineasGrupo() async =>
      [for (final m in (await _db.rpc('lineas_grupo') as List? ?? const [])) Map<String, dynamic>.from(m as Map)];

  /// Agrega una línea (empresa) para la lista de caseta; regresa su id.
  static Future<String> agregarLineaCaseta(String nombre, String grupo) async =>
      await _db.rpc('agregar_linea_caseta', params: {'p_nombre': nombre, 'p_grupo': grupo}) as String;

  /// Todas las líneas con su grupo (propia, excepcion, permisionario u otra).
  static Future<List<Fila>> lineasTaller() async =>
      [for (final m in (await _db.rpc('lineas_taller') as List? ?? const [])) Map<String, dynamic>.from(m as Map)];

  static Future<void> guardarLineasCaseta(List<String> propias, List<String> excepciones, List<String> permisionarios) =>
      _db.rpc('guardar_lineas_caseta', params: {
        'p': {'propias': propias, 'excepciones': excepciones, 'permisionarios': permisionarios},
      });

  static Future<void> renombrarLinea(String id, String nombre) =>
      _db.rpc('renombrar_linea', params: {'p_id': id, 'p_nombre': nombre});

  static Future<void> quitarUnidadRegistrada(String id) => _db.rpc('quitar_unidad_registrada', params: {'p_id': id});

  static Future<List<Fila>> empresas() async =>
      _lista(await _db.from('empresas').select('id, nombre').eq('activo', true).order('nombre'));

  // ----- Caseta y reportes (Fase 1C y 1E) -----

  static Future<void> permitirSalidaOt(String id, bool permite, String? nota) =>
      _db.rpc('permitir_salida_ot', params: {'p_id': id, 'p_permite': permite, 'p_nota': nota});

  // Operador asignado a cada tracto
  static Future<Fila> asignarOperador(String unidadId, String? operadorId, [String? nota]) async =>
      Map<String, dynamic>.from(await _db.rpc('asignar_operador',
          params: {'p_unidad': unidadId, 'p_operador': operadorId, 'p_nota': nota}) as Map);
  static Future<List<Fila>> historialAsignaciones({String? unidadId, String? operadorId}) async =>
      _lista(await _db.rpc('historial_asignaciones', params: {'p_unidad': unidadId, 'p_operador': operadorId}) as List);

  // Solicitud de OT desde el inventario y entrada registrada por taller
  static Future<Fila> solicitarOt(Fila p) async =>
      Map<String, dynamic>.from(await _db.rpc('solicitar_ot', params: {'p': p}) as Map);
  static Future<void> responderSolicitudOt(String id, bool aceptar, [String? motivo]) =>
      _db.rpc('responder_solicitud_ot', params: {'p_id': id, 'p_aceptar': aceptar, 'p_motivo': motivo});
  static Future<Fila> entradaTaller(Fila p) async =>
      Map<String, dynamic>.from(await _db.rpc('entrada_taller', params: {'p': p}) as Map);
  static Future<List<Fila>> unidadesFueraDePatio() async => _lista(await _db.rpc('unidades_fuera_de_patio') as List);
  static Future<Fila> tallerDeUnidad(String unidadId) async =>
      Map<String, dynamic>.from(await _db.rpc('taller_de_unidad', params: {'p_unidad': unidadId}) as Map? ?? const {});

  static Future<Fila> reporteAvanzado(DateTime desde, DateTime hasta) async => Map<String, dynamic>.from(await _db
      .rpc('reporte_taller_avanzado', params: {'p_desde': fechaIso(desde), 'p_hasta': fechaIso(hasta)}) as Map);

  static Future<List<Fila>> _rpcLista(String fn, Map<String, dynamic> p) async =>
      [for (final m in (await _db.rpc(fn, params: p) as List? ?? const [])) Map<String, dynamic>.from(m as Map)];

  static Future<List<Fila>> reporteOrdenes(DateTime d, DateTime h) =>
      _rpcLista('reporte_taller_ordenes', {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)});
  static Future<List<Fila>> reporteMecanicos(DateTime d, DateTime h) =>
      _rpcLista('reporte_taller_mecanicos', {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)});
  static Future<List<Fila>> reporteUnidades(DateTime d, DateTime h) =>
      _rpcLista('reporte_taller_unidades', {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)});
  static Future<List<Fila>> reporteDieselOperadores(DateTime d, DateTime h) =>
      _rpcLista('reporte_diesel_operadores', {'p_desde': fechaIso(d), 'p_hasta': fechaIso(h)});
  static Future<Fila> expedienteTaller(String unidadId) async =>
      Map<String, dynamic>.from(await _db.rpc('expediente_taller_unidad', params: {'p_unidad': unidadId}) as Map);

}

const tiposDocumento = {
  'tarjeta_circulacion': 'Tarjeta de circulación',
  'verificacion_contaminantes': 'Verificación de contaminantes',
  'verificacion_fisicomecanica': 'Verificación físico-mecánica',
  'poliza_seguro': 'Aseguranza MX',
  'permiso_sct': 'Permiso SCT',
  'seguro_usa': 'Aseguranza USA',
  'tag_puente_colombia': 'TAG Puente Colombia',
  'tag_laredo_expo': 'TAG Laredo Expo',
  'tag_laredo_impo': 'TAG Laredo Impo',
  'tag_anam': 'TAG ANAM',
  'otro': 'Otro',
};

const tiposOperador = {'permisionario': 'Permisionario', 'nacional': 'Nacional', 'b1': 'B1', 'transfer': 'Transfer'};
const serviciosUnidad = {'nacional': 'Nacional', 'b1_transfer': 'B1 / Transfer'};

bool esSeguro(String? tipo) => tipo == 'poliza_seguro' || tipo == 'seguro_usa';
bool esTag(String? tipo) => tipo?.startsWith('tag_') ?? false;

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
