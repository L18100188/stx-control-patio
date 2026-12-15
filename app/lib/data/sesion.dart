import '../models/perfil.dart';

/// Perfil de quien usa la app en este momento (lo fija AuthGate al entrar).
class Sesion {
  static Perfil? perfil;

  /// El bloqueo del pase rojo y de la caseta aplica solo a los guardias.
  static bool get esGuardia => perfil?.rol == Rol.caseta;
}
