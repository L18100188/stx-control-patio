import 'revision_salida_screen.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/push.dart';
import '../data/repositorio.dart';
import '../data/sesion.dart';
import '../data/tiempo_real.dart';
import '../models/perfil.dart';
import '../operaciones/operaciones.dart' deferred as ops;
import '../taller/taller.dart' deferred as taller;
import '../theme.dart';
import '../widgets/estado_notificaciones.dart';
import '../widgets/aviso_cola.dart';
import '../widgets/avisos_caseta.dart';
import '../widgets/aviso_conteo.dart';
import '../widgets/en_espera.dart';
import '../widgets/resumen_patio.dart';
import '../widgets/resumen_inventario.dart';
import '../widgets/resumen_taller.dart';
import '../widgets/visual.dart';
import 'accesos_screen.dart';
import 'conteo_screen.dart';
import 'incidencias_screen.dart';
import 'pase_screen.dart';
import 'movimiento_screen.dart';
import 'inventario_correo_screen.dart';
import 'patio_screen.dart';
import 'pendientes_screen.dart';
import 'reportes_screen.dart';
import 'tablero_screen.dart';
import 'turno_screen.dart';
import 'usuarios_screen.dart';

class HomeScreen extends StatefulWidget {
  final Perfil perfil;

  const HomeScreen({super.key, required this.perfil});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _version = 0; // cambia para recargar el resumen

  Perfil get perfil => widget.perfil;

  EscuchaCambios? _escuchaBloqueo;
  bool _paseAbierto = false;
  Seccion? _seccion; // null = la primera disponible

  static const _clavePreferencia = 'seccion_inicio';
  static const _claveMenuChico = 'menu_lateral_chico';
  bool _menuChico = false; // PC: menú lateral solo con íconos

  void _alternarMenu() {
    setState(() => _menuChico = !_menuChico);
    SharedPreferences.getInstance().then((p) => p.setBool(_claveMenuChico, _menuChico)).catchError((_) => true);
  }

  /// Secciones que ve este usuario, en orden.
  List<Seccion> get _secciones => [
        if (const {Rol.admin, Rol.despachador, Rol.caseta, Rol.consulta, Rol.direccion, Rol.gerencia}
            .contains(perfil.rol))
          Seccion.caseta,
        if (perfil.tieneOperaciones) Seccion.operaciones,
        if (perfil.tieneTaller) Seccion.taller,
        if (perfil.administraTaller) Seccion.inventario,
        if (perfil.cargaDiesel) Seccion.diesel,
        if (perfil.esAdmin) Seccion.admin,
      ];

  Seccion get _actual {
    final s = _secciones;
    return s.contains(_seccion) ? _seccion! : s.first;
  }

  Future<void> _leerSeccion() async {
    try {
      final p = await SharedPreferences.getInstance();
      final nombre = p.getString(_clavePreferencia);
      final s = Seccion.values.where((x) => x.name == nombre).firstOrNull;
      final chico = p.getBool(_claveMenuChico) ?? false;
      if (!mounted) return;
      setState(() {
        if (s != null && _secciones.contains(s)) _seccion = s;
        _menuChico = chico;
      });
    } catch (_) {}
  }

  void _cambiarSeccion(Seccion s) {
    if (s == _actual) return;
    setState(() => _seccion = s);
    SharedPreferences.getInstance().then((p) => p.setString(_clavePreferencia, s.name)).catchError((_) => true);
  }

  @override
  void initState() {
    super.initState();
    _leerSeccion();
    Push.abrir.addListener(_desdeNotificacion);
    WidgetsBinding.instance.addPostFrameCallback((_) => _desdeNotificacion());
    // Operaciones: si alguien me entregó el turno, lo veo al entrar y confirmo de enterado
    if (perfil.tieneOperaciones) WidgetsBinding.instance.addPostFrameCallback((_) => _avisarTurno());
    // Guardia: si hay una unidad esperando autorización, su pase rojo aparece de
    // inmediato y también en cualquier otro teléfono donde esté un guardia.
    if (perfil.rol == Rol.caseta) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revisarBloqueo());
      try {
        _escuchaBloqueo = EscuchaCambios('bloqueo', ['movimientos'], () {
          if (mounted && !_paseAbierto) _revisarBloqueo();
        });
      } catch (_) {}
    }
  }

  Future<void> _avisarTurno() async {
    try {
      await ops.loadLibrary();
    } catch (_) {
      return;
    }
    if (mounted) await ops.avisarTurnoPendiente(context);
  }

  /// El usuario tocó una notificación: abre la pantalla que corresponde.
  void _desdeNotificacion() {
    final datos = Push.abrir.value;
    if (datos == null || !mounted) return;
    Push.abrir.value = null;
    final pantalla = datos['pantalla'];
    final mov = datos['movimiento_id'] as String?;
    if (pantalla == 'tareas' && perfil.rol == Rol.mecanico) {
      _abrirTaller(() => taller.MisTareasScreen());
    } else if (pantalla == 'ot' && datos['ot_id'] != null && perfil.tieneTaller) {
      _abrirTaller(() => taller.OtDetalleScreen(id: '${datos['ot_id']}', permisos: _permisosOt));
    } else if ((pantalla == 'pendientes' || pantalla == 'incidencias') && perfil.puedeSupervisar) {
      if (_secciones.contains(Seccion.caseta)) _cambiarSeccion(Seccion.caseta);
      _abrir(PendientesScreen(perfil: perfil, pestana: pantalla == 'incidencias' ? 1 : 0));
    } else if (pantalla == 'preventivo' && perfil.administraTaller) {
      final u = datos['unidad_id'];
      _abrirTaller(() => u == null
          ? taller.PreventivoScreen(permisos: _permisosOt)
          : taller.PreventivoUnidadScreen(unidadId: '$u', permisos: _permisosOt));
    } else if (pantalla == 'inventario' && perfil.administraTaller) {
      _cambiarSeccion(Seccion.inventario);
      _abrirInventario('por_comprar');
    } else if (pantalla == 'retenciones' && perfil.administraTaller) {
      _abrirTaller(() => taller.RetencionesScreen());
    } else if (pantalla == 'revision_salida' && (perfil.rol == Rol.caseta || perfil.rol == Rol.admin)) {
      _abrir(const SalidasPorRevisarScreen());
    } else if (pantalla == 'ops_movimiento' && datos['ops_id'] != null) {
      _abrirOps(() => ops.DetalleOpsScreen(id: '${datos['ops_id']}'));
    } else if (pantalla == 'pase' && mov != null && !_paseAbierto) {
      _abrir(PaseScreen(movimientoId: mov));
    }
  }

  @override
  void dispose() {
    Push.abrir.removeListener(_desdeNotificacion);
    _escuchaBloqueo?.cerrar();
    super.dispose();
  }

  /// Devuelve true si la caseta está bloqueada (y abre el pase rojo).
  Future<bool> _revisarBloqueo() async {
    if (_paseAbierto) return true;
    try {
      final id = await Repositorio().movimientoBloqueante();
      if (id == null || !mounted) return false;
      // Cierra cualquier pantalla abierta (formulario, patio…) y muestra el pase
      if (perfil.rol == Rol.caseta) Navigator.of(context).popUntil((r) => r.isFirst);
      _paseAbierto = true;
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PaseScreen(movimientoId: id)));
      _paseAbierto = false;
      if (mounted) setState(() => _version++);
      return true;
    } catch (_) {
      _paseAbierto = false;
      return false; // sin señal: el servidor validará al enviar
    }
  }

  Future<void> _abrirMovimiento(TipoMovimiento tipo) async {
    if (await _revisarBloqueo()) return;
    if (!mounted) return;
    await _abrir(MovimientoScreen(tipo: tipo));
  }

  /// Abre una pantalla del módulo de taller (en la web lo descarga la primera vez).
  Future<void> _abrirTaller(Widget Function() crear) async {
    try {
      await taller.loadLibrary();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No se pudo cargar el módulo de taller. Revisa tu conexión.')));
      }
      return;
    }
    if (!mounted) return;
    await _abrir(crear());
  }

  /// Abre una pantalla del módulo de operaciones (en la web lo descarga la primera vez).
  Future<void> _abrirOps(Widget Function() crear) async {
    try {
      await ops.loadLibrary();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No se pudo cargar el módulo de operaciones. Revisa tu conexión.')));
      }
      return;
    }
    if (!mounted) return;
    ops.FuenteOps.comercial = perfil.comercialOps;
    ops.FuenteOps.factura = perfil.facturaOps;
    await _abrir(crear());
  }

  Future<void> _abrir(Widget pantalla) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => pantalla));
    if (mounted) setState(() => _version++);
  }

  List<_Opcion> _opcionesDe(Seccion s) => switch (s) {
        Seccion.caseta => _opcionesCaseta,
        Seccion.operaciones => _opcionesOperaciones,
        Seccion.taller => _opcionesTaller,
        Seccion.inventario => _opcionesInventario,
        Seccion.diesel => _opcionesDiesel,
        Seccion.admin => _opcionesAdmin,
      };

  List<_Opcion> get _opcionesCaseta => [
    if (perfil.puedeOperar) ...[
      _Opcion(
        'Entrada de unidad',
        Icons.login_rounded,
        'Caja, trompo y sellos',
        const Color(0xFF2E7D32),
        () => _abrirMovimiento(TipoMovimiento.entrada),
      ),
      _Opcion(
        'Salida de unidad',
        Icons.logout_rounded,
        'Caja, trompo y sellos',
        const Color(0xFFEF6C00),
        () => _abrirMovimiento(TipoMovimiento.salida),
      ),
      _Opcion(
        'Personal',
        Icons.badge_outlined,
        'Empleados',
        const Color(0xFF3949AB),
        () => _abrir(AccesosScreen(tipo: TipoAcceso.empleado, perfil: perfil)),
      ),
      _Opcion(
        'Visitantes',
        Icons.engineering_outlined,
        'Visitantes y mecánicos',
        const Color(0xFF00897B),
        () => _abrir(AccesosScreen(tipo: TipoAcceso.visitante, perfil: perfil)),
      ),
      _Opcion(
        'Vehículo particular',
        Icons.directions_car_outlined,
        'Conductor y acompañantes',
        const Color(0xFF8E24AA),
        () => _abrir(AccesosScreen(tipo: TipoAcceso.vehiculo, perfil: perfil)),
      ),
    ],
    _Opcion(
      'Patio',
      Icons.grid_view_rounded,
      'Inventario en vivo',
      ColoresStx.azulClaro,
      () => _abrir(PatioScreen(perfil: perfil)),
    ),
    if (perfil.rol == Rol.caseta || perfil.rol == Rol.admin)
      _Opcion('Revisión de documentos', Icons.fact_check_outlined, 'Salidas a viaje o cruce', const Color(0xFF6D4C41),
          () => _abrir(const SalidasPorRevisarScreen())),
    if (perfil.rol == Rol.caseta)
      _Opcion('Reportar incidencia', Icons.campaign_outlined, 'Avisar al despachador', const Color(0xFFC62828),
          () => reportarIncidencia(context)),
    if (perfil.puedeOperar || perfil.puedeSupervisar)
      _Opcion('Conteo de patio', Icons.fact_check_outlined, 'Revisión física por turno', const Color(0xFF455A64),
          () => _abrir(ConteoScreen(perfil: perfil))),
    if (perfil.puedeOperar || perfil.puedeSupervisar)
      _Opcion(
        'Entrega de turno',
        Icons.handshake_outlined,
        perfil.puedeOperar ? 'Resumen y firmas al cambiar de guardia' : 'Historial de entregas',
        const Color(0xFF00695C),
        () => _abrir(TurnoScreen(perfil: perfil)),
      ),
    if (perfil.puedeSupervisar)
      _Opcion(
        'Pendientes',
        Icons.warning_amber_rounded,
        'Anomalías y conflictos',
        ColoresStx.rojo,
        () => _abrir(PendientesScreen(perfil: perfil)),
      ),
    if (perfil.puedeVerReportes)
      _Opcion(
        'Tablero',
        Icons.bar_chart_rounded,
        'Gráficas del patio',
        const Color(0xFF00838F),
        () => _abrir(const TableroScreen()),
      ),
    if (perfil.puedeVerReportes)
      _Opcion(
        'Reportes',
        Icons.assessment_outlined,
        'Historial y Excel',
        const Color(0xFF0277BD),
        () => _abrir(const ReportesScreen()),
      ),
  ];

  // Sin tipo: las clases del módulo diferido no se pueden nombrar aquí. Solo se
  // usa dentro de _abrirTaller, cuando el módulo ya está cargado.
  dynamic get _permisosOt =>
      taller.PermisosOt(administra: perfil.administraTaller, autoriza: perfil.esAdmin);

  List<_Opcion> get _opcionesTaller => [
    // El mecánico con usuario (opcional) solo consulta
    if (perfil.rol == Rol.mecanico) ...[
      _Opcion('Mis tareas', Icons.handyman, 'Lo que me asignó taller', const Color(0xFFEF6C00),
          () => _abrirTaller(() => taller.MisTareasScreen())),
      _Opcion('Órdenes abiertas', Icons.assignment_outlined, 'Unidades en taller', const Color(0xFF1565C0),
          () => _abrirTaller(() => taller.OtAbiertasMecanicoScreen())),
    ] else ...[
    if (perfil.administraTaller)
      _Opcion('Unidades y asignaciones', Icons.format_list_bulleted, 'Operador y si está en taller, externo o libre',
          const Color(0xFF3949AB), () => _abrirTaller(() => taller.FlotaScreen(permisos: _permisosOt))),
    if (perfil.administraTaller)
      _Opcion('Preventivo', Icons.event_repeat, 'Servicios por km o por fecha', const Color(0xFF00897B),
          () => _abrirTaller(() => taller.PreventivoScreen(permisos: _permisosOt))),
    if (perfil.tieneTaller)
      _Opcion('Órdenes de trabajo', Icons.assignment_outlined, 'OT, autorización y tareas', const Color(0xFFEF6C00),
          () => _abrirTaller(() => taller.OrdenesScreen(permisos: _permisosOt))),
    if (perfil.esAdmin)
      _Opcion('Por autorizar', Icons.verified_outlined, 'OT que esperan tu autorización', const Color(0xFF8E24AA),
          () => _abrirTaller(() => taller.OrdenesScreen(permisos: _permisosOt, soloPorAutorizar: true))),
    if (perfil.administraTaller)
      _Opcion('Tablero de taller', Icons.dashboard_outlined, 'Marcar tareas de los mecánicos', const Color(0xFF00897B),
          () => _abrirTaller(() => taller.TableroTallerScreen(permisos: _permisosOt))),
    if (perfil.administraTaller)
      _Opcion('Facturas y gastos', Icons.receipt_long_outlined, 'Facturas y cotizaciones de las OT', const Color(0xFF2E7D32),
          () => _abrirTaller(() => taller.GastosTallerScreen(permisos: _permisosOt))),
    if (perfil.administraTaller)
      _Opcion('Análisis y gráficas', Icons.query_stats, 'Rendimiento, fallas, costos y operadores', const Color(0xFF6A1B9A),
          () => _abrirTaller(() => taller.AnalisisTallerScreen(permisos: _permisosOt))),
    if (perfil.esAdmin && perfil.tieneTaller)
      _Opcion('Costo por unidad', Icons.payments_outlined, 'Diésel y mantenimiento por tracto y caja', const Color(0xFF2E7D32),
          () => _abrirTaller(() => taller.CostoUnidadesScreen())),
    if (perfil.administraTaller)
      _Opcion('Reportes de taller', Icons.insights_outlined, 'Por OT, unidad, mecánico y diésel por operador',
          const Color(0xFF283593), () => _abrirTaller(() => taller.ReportesTallerScreen(permisos: _permisosOt))),
    if (perfil.administraTaller)
      _Opcion('Link para operadores', Icons.qr_code_2, 'Reportes de falla sin cuenta', const Color(0xFF00838F),
          () => _abrirTaller(() => taller.LinkOperadoresScreen())),
    if (perfil.administraTaller)
      _Opcion('Personal de taller', Icons.engineering_outlined, 'Mecánicos y ayudantes', const Color(0xFF5D4037),
          () => _abrirTaller(() => taller.PersonalTallerScreen())),
    if (perfil.tieneTaller) ...[
      _Opcion('Unidades de STX', Icons.local_shipping_outlined, 'Expediente y documentos', const Color(0xFF1565C0),
          () => _abrirTaller(() => taller.UnidadesTallerScreen(puedeEditar: perfil.administraTaller, autoriza: perfil.esAdmin))),
      _Opcion('Operadores', Icons.groups_outlined, 'Altas y bajas de operadores', const Color(0xFF00838F),
          () => _abrirTaller(() => taller.OperadoresScreen(puedeEditar: perfil.administraTaller))),
      if (perfil.administraTaller)
        _Opcion('Líneas de caseta', Icons.alt_route, 'Propias, excepciones y permisionarios', const Color(0xFF1E88E5),
            () => _abrirTaller(() => taller.LineasCasetaScreen())),
      _Opcion('Proveedores', Icons.storefront_outlined, 'Talleres, refacciones y llantas', const Color(0xFF6D4C41),
          () => _abrirTaller(() => taller.ProveedoresScreen(puedeEditar: perfil.administraTaller))),
    ],
    // Quien solo tiene taller (jefe) también consulta el patio
    if (!_secciones.contains(Seccion.caseta))
      _Opcion('Patio', Icons.grid_view_rounded, 'Qué unidades están dentro', ColoresStx.azulClaro,
          () => _abrir(PatioScreen(perfil: perfil))),
    ],
  ];

  void _abrirInventario(String destino) => _abrirTaller(() => switch (destino) {
        'por_comprar' => taller.PorComprarScreen(),
        'movimientos' => taller.MovimientosInventarioScreen(),
        'conteo' => taller.ConteoInventarioScreen(),
        'reportes' => taller.ReporteInventarioScreen(),
        'compra' => taller.CompraScreen(),
        'vale' => taller.ValeSalidaScreen(),
        _ => taller.InventarioScreen(puedeEditar: perfil.administraTaller),
      });

  List<_Opcion> get _opcionesInventario => [
    _Opcion('Existencias', Icons.inventory_2_outlined, 'Catálogo, kárdex y altas', const Color(0xFF6D4C41),
        () => _abrirInventario('existencias')),
    _Opcion('Entrada de compra', Icons.add_box_outlined, 'Una factura con varias refacciones', const Color(0xFF2E7D32),
        () => _abrirInventario('compra')),
    _Opcion('Vale de salida', Icons.outbox_outlined, 'Refacciones a una OT o uso general', const Color(0xFFC62828),
        () => _abrirInventario('vale')),
    _Opcion('Conteo físico', Icons.fact_check_outlined, 'Contar por ubicación y ajustar', const Color(0xFF6A1B9A),
        () => _abrirInventario('conteo')),
    _Opcion('Por comprar', Icons.shopping_cart_outlined, 'Lo que está en el mínimo, por proveedor', const Color(0xFFEF6C00),
        () => _abrirInventario('por_comprar')),
    _Opcion('Movimientos', Icons.swap_vert, 'Entradas, vales, devoluciones y ajustes', const Color(0xFF1565C0),
        () => _abrirInventario('movimientos')),
    _Opcion('Reportes de inventario', Icons.bar_chart, 'Consumo por unidad, compras y faltantes', const Color(0xFF283593),
        () => _abrirInventario('reportes')),
  ];

  List<_Opcion> get _opcionesOperaciones => [
    if (perfil.veCruces)
    _Opcion('Tablero de cruces', Icons.view_list_rounded,
        perfil.operaCruces
            ? 'Documentos, asignación y estatus'
            : (perfil.esServicioCliente ? 'Solicitudes y estatus de STX' : 'Consulta de movimientos'),
        const Color(0xFF283593),
        () => _abrirOps(() => ops.TableroCrucesScreen(opera: perfil.operaCruces, servicio: perfil.esServicioCliente))),
    if (perfil.veNacional)
    _Opcion('Tablero nacional', Icons.route, perfil.operaNacional ? 'Viajes, tramos, seguimiento y POD' : 'Consulta de viajes nacionales',
          const Color(0xFF00695C),
          () => _abrirOps(() => ops.TableroCrucesScreen(
              area: 'nacional', opera: perfil.operaNacional, servicio: perfil.esServicioCliente && !perfil.operaNacional))),
    if (perfil.comercialOps || perfil.facturaOps)
      _Opcion(perfil.comercialOps ? 'Mi tablero de servicio' : 'Por facturar', Icons.traffic_outlined,
          perfil.comercialOps ? 'Semáforo, alertas, estatus al cliente y cierre' : 'Servicios listos para facturar',
          const Color(0xFFC62828),
          () => _abrirOps(() => ops.ServicioClienteScreen(filtroInicial: perfil.comercialOps ? null : ops.Semaforo.listo))),
    if (perfil.comercialOps || perfil.facturaOps)
      _Opcion('Clientes y tarifas', Icons.business_outlined, 'Catálogo de clientes, contactos, tarifas y plantillas',
          const Color(0xFF1565C0), () => _abrirOps(() => ops.ClientesScreen())),
    if (perfil.comercialOps || perfil.facturaOps)
      _Opcion('Indicadores por cliente', Icons.insights_outlined, 'Puntualidad, incidencias, cierre y Excel',
          const Color(0xFF2E7D32), () => _abrirOps(() => ops.IndicadoresClientesScreen())),
    _Opcion('Servicios armados', Icons.assignment_outlined, 'Servicio completo, redondos y stops con sus tramos',
        const Color(0xFF4527A0),
        () => _abrirOps(() => ops.OrdenesScreen(
            opera: perfil.esServicioCliente || perfil.operaCruces || perfil.operaNacional,
            servicio: perfil.esServicioCliente))),
    if (perfil.operaCruces)
      _Opcion(perfil.operaNacional ? 'Entrega de turno · Internacional' : 'Entrega de turno', Icons.swap_horizontal_circle_outlined,
          'Cruces: pendiente, en ruta e imprevistos', const Color(0xFF5D4037),
          () => _abrirOps(() => ops.TurnoOpsScreen(area: 'americano'))),
    if (perfil.operaNacional)
      _Opcion(perfil.operaCruces ? 'Entrega de turno · Nacional' : 'Entrega de turno', Icons.swap_horizontal_circle_outlined,
          'Nacional: pendiente, en ruta e imprevistos', const Color(0xFF4E342E),
          () => _abrirOps(() => ops.TurnoOpsScreen(area: 'nacional'))),
    // Los movimientos se crean desde el tablero de cada área
    if (perfil.operaCruces || perfil.operaNacional)
      _Opcion('Jornada de operadores', Icons.event_available, 'Descanso, faltas, vacaciones', const Color(0xFF6A1B9A),
          () => _abrirOps(() => ops.JornadaScreen(
              area: perfil.operaCruces && !perfil.operaNacional
                  ? 'americano'
                  : (perfil.operaNacional && !perfil.operaCruces ? 'nacional' : null)))),
    if (perfil.supervisaOps)
      _Opcion('Operadores de operaciones', Icons.badge_outlined, 'Quién opera para STX (jornada y asignación)',
          const Color(0xFF00838F), () => _abrirOps(() => ops.OperadoresStxScreen())),
    if (perfil.supervisaOps)
      _Opcion('Alta de operadores', Icons.person_add_alt_1_outlined, 'Datos, tipo y documentos del operador',
          const Color(0xFF2E7D32), () => _abrirTaller(() => taller.OperadoresScreen(puedeEditar: true))),
    if (perfil.supervisaOps)
      _Opcion('Alta de unidades', Icons.local_shipping_outlined, 'Tractos y cajas: datos y documentos',
          const Color(0xFF1565C0), () => _abrirTaller(() => taller.UnidadesTallerScreen(puedeEditar: true, operaciones: true))),
    if (perfil.operaCruces || perfil.operaNacional || perfil.esServicioCliente)
      _Opcion('Lugares', Icons.place_outlined, 'Patios, bodegas, clientes y aduanas', const Color(0xFF6D4C41),
          () => _abrirOps(() => ops.LugaresScreen())),
    _Opcion('Reportes de operaciones', Icons.assessment_outlined, 'Bitácora, operadores, tiempos y Excel', const Color(0xFF0277BD),
        () => _abrirOps(() => ops.ReportesOpsScreen())),
  ];

  List<_Opcion> get _opcionesDiesel => [
    _Opcion('Relleno de diésel', Icons.local_gas_station, 'Solo km y galones', const Color(0xFF2E7D32),
        () => _abrirTaller(() => taller.CargaDieselScreen())),
    _Opcion('Cargas', Icons.receipt_long_outlined, 'Notas de diésel y alertas', const Color(0xFF1565C0),
        () => _abrirTaller(() => taller.CargasDieselScreen(administra: perfil.administraTaller))),
    if (perfil.administraTaller) ...[
      _Opcion('Unidades retenidas', Icons.lock_outline, 'Rendimiento bajo: liberar salida', const Color(0xFFC62828),
          () => _abrirTaller(() => taller.RetencionesScreen())),
      _Opcion('Rendimiento', Icons.speed, 'Km por litro de cada unidad', const Color(0xFFEF6C00),
          () => _abrirTaller(() => taller.RendimientoDieselScreen())),
      _Opcion('Tanque y pipas', Icons.propane_tank_outlined, 'Entradas contra cargas', const Color(0xFF6D4C41),
          () => _abrirTaller(() => taller.TanqueDieselScreen())),
      _Opcion('Reportes de diésel', Icons.bar_chart, 'Pipas, rellenos, unidades y operadores', const Color(0xFF283593),
          () => _abrirTaller(() => taller.ReportesDieselScreen())),
    ],
  ];

  List<_Opcion> get _opcionesAdmin => [
    if (perfil.esAdmin)
      _Opcion('Ajustes de taller', Icons.tune, 'Monto de autorización y avisos', const Color(0xFF37474F),
          () => _abrirTaller(() => taller.AjustesTallerScreen())),
    if (perfil.esAdmin)
      _Opcion('Correos y avisos', Icons.schedule_send_outlined, 'Inventario, recordatorios y destinatarios', const Color(0xFF6A1B9A),
          () => _abrir(const InventarioCorreoScreen())),
    if (perfil.esAdmin)
      _Opcion(
        'Usuarios',
        Icons.manage_accounts_outlined,
        'Caseta, taller y dirección',
        const Color(0xFF5D4037),
        () => _abrir(const UsuariosScreen()),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final secciones = _secciones;
    final actual = _actual;
    final ancho = MediaQuery.sizeOf(context).width;
    final lateral = secciones.length > 1 && ancho >= 900;

    final contenido = RefreshIndicator(
      onRefresh: () async => setState(() => _version++),
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _Encabezado(
            perfil: perfil,
            seccion: secciones.length > 1 ? actual : null,
            onSalir: () => _confirmarSalida(context),
            onProbar: Push.esAndroid ? () => mostrarEstadoNotificaciones(context) : null,
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: KeyedSubtree(
                    key: ValueKey(actual),
                    child: _cuerpoSeccion(actual),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (secciones.length < 2) return Scaffold(body: contenido);

    final indice = secciones.indexOf(actual);
    if (lateral) {
      return Scaffold(
        body: Row(
          children: [
            _MenuLateral(
              secciones: secciones,
              actual: actual,
              compacto: ancho < 1200,
              chico: _menuChico,
              alElegir: _cambiarSeccion,
              alAlternar: _alternarMenu,
            ),
            const VerticalDivider(width: 1),
            Expanded(child: contenido),
          ],
        ),
      );
    }
    return Scaffold(
      body: contenido,
      bottomNavigationBar: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: 78,
          indicatorColor: actual.color.withValues(alpha: 0.18),
          iconTheme: WidgetStateProperty.resolveWith((e) => e.contains(WidgetState.selected)
              ? IconThemeData(size: 32, color: actual.color)
              : IconThemeData(size: 28, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          labelTextStyle: WidgetStateProperty.resolveWith((e) => e.contains(WidgetState.selected)
              ? TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: actual.color)
              : const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        ),
        child: NavigationBar(
          selectedIndex: indice,
          onDestinationSelected: (i) => _cambiarSeccion(secciones[i]),
          destinations: [
            for (final s in secciones)
              NavigationDestination(
                icon: Icon(s.icono),
                selectedIcon: Icon(s.iconoLleno),
                label: s.titulo,
              ),
          ],
        ),
      ),
    );
  }

  Widget _cuerpoSeccion(Seccion s) {
    final opciones = _opcionesDe(s);
    final caseta = s == Seccion.caseta;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (caseta) ...[
          Transform.translate(
            offset: const Offset(0, -28),
            child: ResumenPatio(key: ValueKey(_version)),
          ),
          Transform.translate(offset: const Offset(0, -16), child: const AvisoCola()),
          if (perfil.puedeOperar || perfil.puedeSupervisar)
            Transform.translate(
              offset: const Offset(0, -16),
              child: AvisoConteoDiario(
                key: ValueKey('conteo$_version'),
                onAbrir: () => _abrir(ConteoScreen(perfil: perfil)),
              ),
            ),
          if (perfil.puedeOperar || perfil.puedeSupervisar)
            Transform.translate(offset: const Offset(0, -16), child: const UnidadesEnEspera()),
          if (perfil.rol == Rol.direccion)
            Transform.translate(offset: const Offset(0, -16), child: const InterruptorAvisosCaseta()),
        ] else if (s == Seccion.inventario)
          Transform.translate(
            offset: const Offset(0, -28),
            child: ResumenInventario(key: ValueKey('inv$_version'), onAbrir: _abrirInventario),
          )
        else if (s == Seccion.taller && perfil.administraTaller)
          Transform.translate(
            offset: const Offset(0, -28),
            child: ResumenTaller(
              key: ValueKey('taller$_version'),
              onAbrir: () => _abrirTaller(() => taller.PanelTallerScreen(permisos: _permisosOt)),
              onAbrirOt: (id) => _abrirTaller(() => taller.OtDetalleScreen(id: id, permisos: _permisosOt)),
              onAbrirPreventivo: () =>
                  _abrirTaller(() => taller.PreventivoScreen(permisos: _permisosOt, filtro: 'vencido')),
            ),
          )
        else
          const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, c) {
            final columnas = c.maxWidth > 760 ? 4 : (c.maxWidth > 520 ? 3 : 2);
            const espacio = 12.0;
            final ancho = (c.maxWidth - espacio * (columnas - 1)) / columnas;
            // Alto según el ancho, pero nunca menor a lo que necesitan el ícono y el
            // texto con el tamaño de letra del teléfono (letra grande = tarjeta más alta)
            final escala = MediaQuery.textScalerOf(context).scale(14) / 14;
            final caja = (ancho * 0.36).clamp(46.0, 84.0);
            final minimo = 28 + caja + 10 + (2 * (caja > 60 ? 24 : 21) + 2 * 17) * escala + 6;
            final alto = math.max(ancho / (c.maxWidth > 760 ? 1.45 : 1.15), minimo);
            // Wrap centrado: la última fila incompleta queda al centro
            return Wrap(
              alignment: WrapAlignment.center,
              spacing: espacio,
              runSpacing: espacio,
              children: [
                for (final (i, o) in opciones.indexed)
                  SizedBox(width: ancho, height: alto, child: _TarjetaOpcion(o))
                      .animate()
                      .fadeIn(delay: (60 * i).ms, duration: 300.ms)
                      .slideY(begin: 0.2, curve: Curves.easeOutCubic),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _confirmarSalida(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('¿Cerrar sesión?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Cerrar sesión')),
        ],
      ),
    );
    if (ok == true) {
      await Push.quitar();
      Sesion.perfil = null;
      await Supabase.instance.client.auth.signOut();
    }
  }
}

class _Encabezado extends StatelessWidget {
  final Perfil perfil;
  final Seccion? seccion;
  final VoidCallback onSalir;
  final VoidCallback? onProbar;
  const _Encabezado({required this.perfil, required this.onSalir, this.onProbar, this.seccion});

  @override
  Widget build(BuildContext context) {
    final icono = switch (perfil.rol) {
      Rol.admin => Icons.admin_panel_settings,
      Rol.despachador => Icons.support_agent,
      Rol.caseta => Icons.security,
      Rol.consulta => Icons.visibility,
      Rol.taller => Icons.build_circle_outlined,
      Rol.direccion => Icons.workspace_premium_outlined,
      Rol.gerencia => Icons.insights_outlined,
      Rol.mecanico => Icons.handyman_outlined,
    };
    return Container(
      decoration: const BoxDecoration(
        gradient: ColoresStx.degradado,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 12, 12, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 930),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const LogoEnPildora(alto: 28),
                  const Spacer(),
                  if (onProbar != null)
                    IconButton(
                      tooltip: 'Notificaciones',
                      color: Colors.white,
                      icon: const Icon(Icons.notifications_active_outlined),
                      onPressed: onProbar,
                    ),
                  IconButton(
                    tooltip: 'Cerrar sesión',
                    color: Colors.white,
                    icon: const Icon(Icons.logout),
                    onPressed: onSalir,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                '${saludo()},',
                style: const TextStyle(color: Colors.white70, fontSize: 16),
              ).animate().fadeIn(duration: 400.ms),
              Text(
                perfil.nombre,
                style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold),
              ).animate().fadeIn(delay: 100.ms, duration: 400.ms).slideX(begin: -0.05),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icono, color: Colors.white, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      perfil.puestoOps ?? perfil.rolTexto,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ).animate().fadeIn(delay: 200.ms),
              if (seccion != null) ...[
                const SizedBox(height: 16),
                Row(
                  key: ValueKey(seccion),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(color: seccion!.color, borderRadius: BorderRadius.circular(10)),
                      child: Icon(seccion!.iconoLleno, color: Colors.white, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        seccion == Seccion.operaciones ? perfil.subtituloOps : seccion!.subtitulo,
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ).animate().fadeIn(duration: 300.ms).slideX(begin: -0.05),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Opcion {
  final String titulo;
  final IconData icono;
  final String descripcion;
  final Color color;
  final VoidCallback onTap;
  const _Opcion(this.titulo, this.icono, this.descripcion, this.color, this.onTap);
}

class _TarjetaOpcion extends StatelessWidget {
  final _Opcion opcion;
  const _TarjetaOpcion(this.opcion);

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return TarjetaPresionable(
      onTap: opcion.onTap,
      child: LayoutBuilder(
        builder: (context, c) {
          // El ícono crece con la tarjeta: más grande en PC, cómodo en celular
          // Mismo tamaño de ícono que se usó para calcular el alto de la tarjeta
          final caja = (c.maxWidth * 0.36).clamp(46.0, 84.0);
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: caja,
                  height: caja,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [opcion.color, Color.lerp(opcion.color, Colors.black, 0.25)!],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(caja * 0.28),
                    boxShadow: [
                      BoxShadow(
                        color: opcion.color.withValues(alpha: 0.35),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(opcion.icono, color: Colors.white, size: caja * 0.55),
                ),
                const SizedBox(height: 12),
                Text(
                  opcion.titulo,
                  textAlign: TextAlign.center,
                  style: (caja > 60 ? tema.textTheme.titleMedium : tema.textTheme.titleSmall)?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  opcion.descripcion,
                  textAlign: TextAlign.center,
                  style: tema.textTheme.bodySmall?.copyWith(color: tema.colorScheme.onSurfaceVariant),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Secciones del menú principal.
enum Seccion {
  caseta('Caseta', 'Caseta y patio', Icons.security_outlined, Icons.security, Color(0xFF1E88E5)),
  operaciones('Operaciones', 'Cruces y movimientos', Icons.route_outlined, Icons.route, Color(0xFF283593)),
  taller('Taller', 'Taller y flota', Icons.build_outlined, Icons.build, Color(0xFFEF6C00)),
  inventario('Inventario', 'Refacciones y almacén', Icons.inventory_2_outlined, Icons.inventory_2, Color(0xFF6D4C41)),
  diesel('Diésel', 'Cargas y rendimiento', Icons.local_gas_station_outlined, Icons.local_gas_station,
      Color(0xFF2E7D32)),
  admin('Admin', 'Administración', Icons.settings_outlined, Icons.settings, Color(0xFF8E24AA));

  final String titulo;
  final String subtitulo;
  final IconData icono;
  final IconData iconoLleno;
  final Color color;
  const Seccion(this.titulo, this.subtitulo, this.icono, this.iconoLleno, this.color);
}

/// Menú lateral de la PC: botones grandes; la sección activa va pintada con su color.
class _MenuLateral extends StatelessWidget {
  final List<Seccion> secciones;
  final Seccion actual;
  final bool compacto; // pantalla mediana: ícono arriba del nombre
  final bool chico; // el usuario lo encogió: solo íconos
  final ValueChanged<Seccion> alElegir;
  final VoidCallback alAlternar;
  const _MenuLateral({
    required this.secciones,
    required this.actual,
    required this.compacto,
    required this.chico,
    required this.alElegir,
    required this.alAlternar,
  });

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final ancho = chico ? 88.0 : (compacto ? 120.0 : 260.0);
    final modo = chico ? _ModoBoton.icono : (compacto ? _ModoBoton.vertical : _ModoBoton.fila);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      width: ancho,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(color: tema.colorScheme.surfaceContainerLow),
      // Se dibuja al ancho final y se recorta mientras se anima: nada se desborda
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: ancho,
        maxWidth: ancho,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: chico ? Alignment.center : Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: IconButton(
                    tooltip: chico ? 'Mostrar menú' : 'Encoger menú',
                    iconSize: 28,
                    onPressed: alAlternar,
                    icon: Icon(chico ? Icons.menu : Icons.menu_open),
                  ),
                ),
              ),
              if (!chico)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                  child: LogoStx(alto: compacto ? 36 : 52),
                )
              else
                const SizedBox(height: 20),
              for (final s in secciones)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: _BotonSeccion(seccion: s, activa: s == actual, modo: modo, onTap: () => alElegir(s)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _ModoBoton { fila, vertical, icono }

class _BotonSeccion extends StatelessWidget {
  final Seccion seccion;
  final bool activa;
  final _ModoBoton modo;
  final VoidCallback onTap;
  const _BotonSeccion({required this.seccion, required this.activa, required this.modo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final compacto = modo != _ModoBoton.fila;
    final colorTexto = activa ? Colors.white : tema.colorScheme.onSurface;
    final icono = Icon(activa ? seccion.iconoLleno : seccion.icono,
        size: compacto ? 32 : 30, color: activa ? Colors.white : seccion.color);
    final texto = Text(
      seccion.titulo,
      overflow: TextOverflow.ellipsis,
      style: tema.textTheme.titleMedium?.copyWith(
        fontSize: compacto ? 15 : 20,
        fontWeight: activa ? FontWeight.bold : FontWeight.w600,
        color: colorTexto,
      ),
    );
    final boton = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(horizontal: compacto ? 8 : 18, vertical: compacto ? 14 : 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: activa
                ? LinearGradient(colors: [seccion.color, Color.lerp(seccion.color, Colors.black, 0.25)!])
                : null,
            color: activa ? null : seccion.color.withValues(alpha: 0.08),
            boxShadow: activa
                ? [BoxShadow(color: seccion.color.withValues(alpha: 0.4), blurRadius: 12, offset: const Offset(0, 4))]
                : null,
          ),
          child: switch (modo) {
            _ModoBoton.icono => Center(child: icono),
            _ModoBoton.vertical =>
              Column(mainAxisSize: MainAxisSize.min, children: [icono, const SizedBox(height: 6), texto]),
            _ModoBoton.fila => Row(children: [icono, const SizedBox(width: 14), Expanded(child: texto)]),
          },
        ),
      ),
    );
    return modo == _ModoBoton.icono ? Tooltip(message: seccion.titulo, child: boton) : boton;
  }
}
