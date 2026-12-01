/// Configuración leída al compilar desde `config.json`
/// (`flutter run --dart-define-from-file=config.json`).
///
/// Solo van aquí la URL del proyecto y la clave pública (Publishable key,
/// o la "anon" en proyectos con claves anteriores).
/// La clave service_role/secret NUNCA debe ir en la app.
class Config {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

  static bool get completa => supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
}
