enum Rol { admin, despachador, caseta, consulta, taller, direccion, gerencia, mecanico }

class Perfil {
  final String id;
  final String nombre;
  final Rol rol;
  final bool puedeAutorizar;
  final bool activo;
  final List<String> modulos;

  const Perfil({
    required this.id,
    required this.nombre,
    required this.rol,
    required this.puedeAutorizar,
    required this.activo,
    this.modulos = const [],
  });

  factory Perfil.desdeMapa(Map<String, dynamic> m) => Perfil(
        id: m['id'] as String,
        nombre: m['nombre'] as String,
        rol: Rol.values.asNameMap()[m['rol']] ?? (throw RolDesconocido('${m['rol']}')),
        puedeAutorizar: m['puede_autorizar'] as bool? ?? false,
        activo: m['activo'] as bool? ?? false,
        modulos: [for (final x in (m['modulos'] as List?) ?? const []) x.toString()],
      );

  /// Registrar entradas y salidas: administrador y guardia.
  /// Admin y director(a): la directora tiene los mismos permisos que el admin.
  bool get esAdmin => rol == Rol.admin || rol == Rol.direccion;
  bool get puedeOperar => esAdmin || rol == Rol.caseta;
  bool get puedeSupervisar => esAdmin || rol == Rol.despachador;
  bool get puedeVerReportes =>
      const {Rol.admin, Rol.despachador, Rol.consulta, Rol.direccion, Rol.gerencia}.contains(rol);
  bool tieneModulo(String m) => esAdmin || modulos.contains(m);

  /// Ve el módulo de taller (expedientes, proveedores…).
  bool get tieneTaller => tieneModulo('taller');

  /// Da de alta unidades, operadores, proveedores y mecánicos: admin,
  /// jefe de taller y su asistente (mismos permisos).
  bool get administraTaller => (esAdmin || rol == Rol.taller) && tieneTaller;
  /// Captura cargas de diésel: taller, admin, o quien tenga el módulo (no el mecánico).
  bool get cargaDiesel => administraTaller || (tieneModulo('diesel') && rol != Rol.mecanico);
  /// Operaciones: ve el tablero (incluye facturación, solo consulta).
  bool get tieneOperaciones => esAdmin || modulos.any((m) => m.startsWith('ops_'));

  /// Opera cruces (despacho americano, supervisor, manager o admin).
  bool get operaCruces =>
      esAdmin || modulos.any((m) => const {'ops_americano', 'ops_supervisor', 'ops_manager'}.contains(m));

  /// Opera viajes nacionales (despacho nacional, supervisor, manager o admin).
  bool get operaNacional =>
      esAdmin || modulos.any((m) => const {'ops_nacional', 'ops_supervisor', 'ops_manager'}.contains(m));

  /// Cada despacho ve solo el tablero de su área; supervisor, manager, admin,
  /// servicio a cliente y consulta ven los dos.
  bool get veCruces => operaCruces || !operaNacional;
  bool get veNacional => operaNacional || !operaCruces;

  /// Servicio a cliente: da de alta solicitudes de STX; despacho asigna.
  /// Servicio a cliente comercial: clientes, tarifas, precios y cierre (igual que _ops_comercial).
  bool get comercialOps =>
      esAdmin || modulos.any((m) => const {'ops_servicio', 'ops_supervisor', 'ops_manager'}.contains(m));

  /// Facturación (consulta de operaciones): marca lo facturado (igual que _ops_factura).
  bool get facturaOps =>
      esAdmin || modulos.any((m) => const {'ops_consulta', 'ops_supervisor', 'ops_manager'}.contains(m));

  /// Supervisor o manager de operaciones (o admin): altas de operadores y unidades,
  /// quién opera para STX, forzar asignaciones.
  bool get supervisaOps => esAdmin || modulos.any((m) => const {'ops_supervisor', 'ops_manager'}.contains(m));

  /// Crea servicios de STX (transfer, colocaciones, nacionales): servicio a cliente,
  /// supervisor, manager y admin. Despacho solo crea trompos y cruces de otras líneas.
  bool get creaStx => comercialOps;

  bool get esServicioCliente => !operaCruces && modulos.contains('ops_servicio');

  /// Qué maneja en operaciones (encabezado del menú): cada puesto ve solo lo suyo.
  String get subtituloOps {
    if (supervisaOps) return 'Cruces, viajes y servicios';
    if (esServicioCliente) return 'Servicios a clientes';
    if (operaCruces && !operaNacional) return 'Cruces y trompos';
    if (operaNacional && !operaCruces) return 'Viajes nacionales y trompos';
    if (facturaOps) return 'Consulta y facturación';
    return 'Cruces y viajes';
  }

  /// Puesto en operaciones (en lugar de "Despachador" o "Consulta").
  String? get puestoOps {
    if (esAdmin) return null;
    if (modulos.contains('ops_manager')) return 'Manager de operaciones';
    if (modulos.contains('ops_supervisor')) return 'Supervisor de operaciones';
    if (modulos.contains('ops_americano') && modulos.contains('ops_nacional')) return 'Despacho americano y nacional';
    if (modulos.contains('ops_americano')) return 'Despacho americano';
    if (modulos.contains('ops_nacional')) return 'Despacho nacional';
    if (modulos.contains('ops_servicio')) return 'Servicio a cliente';
    if (modulos.contains('ops_consulta')) return 'Facturación';
    return null;
  }

  bool get autorizaAnomalias => esAdmin || (rol == Rol.despachador && puedeAutorizar);

  String get rolTexto => switch (rol) {
        Rol.admin => 'Administrador',
        Rol.despachador => 'Despachador',
        Rol.caseta => 'Guardia',
        Rol.consulta => 'Consulta',
        Rol.taller => 'Taller',
        Rol.direccion => 'Director(a)',
        Rol.gerencia => 'Gerencia',
        Rol.mecanico => 'Mecánico',
      };
}

/// El servidor tiene un rol que esta versión de la app no conoce (la app está
/// desactualizada).
class RolDesconocido implements Exception {
  final String rol;
  const RolDesconocido(this.rol);
  @override
  String toString() => 'Tu usuario tiene el rol "$rol", que esta versión de la app no conoce.';
}
