enum Rol { admin, despachador, caseta, consulta }

class Perfil {
  final String id;
  final String nombre;
  final Rol rol;
  final bool puedeAutorizar;
  final bool activo;

  const Perfil({
    required this.id,
    required this.nombre,
    required this.rol,
    required this.puedeAutorizar,
    required this.activo,
  });

  factory Perfil.desdeMapa(Map<String, dynamic> m) => Perfil(
        id: m['id'] as String,
        nombre: m['nombre'] as String,
        rol: Rol.values.byName(m['rol'] as String),
        puedeAutorizar: m['puede_autorizar'] as bool? ?? false,
        activo: m['activo'] as bool? ?? false,
      );

  /// Registrar entradas y salidas: administrador y guardia.
  bool get puedeOperar => rol == Rol.admin || rol == Rol.caseta;
  bool get puedeSupervisar => rol == Rol.admin || rol == Rol.despachador;
  bool get puedeVerReportes => rol != Rol.caseta;
  bool get autorizaAnomalias => rol == Rol.admin || (rol == Rol.despachador && puedeAutorizar);

  String get rolTexto => switch (rol) {
        Rol.admin => 'Administrador',
        Rol.despachador => 'Despachador',
        Rol.caseta => 'Guardia',
        Rol.consulta => 'Consulta',
      };
}
