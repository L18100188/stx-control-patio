/// Configuración leída al compilar desde `config.json`
/// (`flutter run --dart-define-from-file=config.json`).
///
/// Solo van aquí la URL del proyecto y la clave pública (Publishable key,
/// o la "anon" en proyectos con claves anteriores).
/// La clave service_role/secret NUNCA debe ir en la app.
class Config {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  /// Terminación para usuarios sin correo ("guardia1" -> "guardia1@dominio").
  /// Debe coincidir con el secreto DOMINIO_USUARIOS de la función admin-usuarios.
  static const dominioUsuarios =
      String.fromEnvironment('DOMINIO_USUARIOS', defaultValue: 'usuarios.stx-patio.invalid');

  /// Convierte lo que escribe la persona en el correo con el que entra.
  static String correoDeUsuario(String texto) {
    final t = texto.trim().toLowerCase();
    return t.contains('@') ? t : '$t@$dominioUsuarios';
  }

  /// Dirección del panel web (opcional), para mostrar el link de reportes en la app Android.
  static const panelUrl = String.fromEnvironment('PANEL_URL');

  static bool get completa => supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
}
