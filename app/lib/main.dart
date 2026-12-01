import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'screens/auth_gate.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Config.completa) {
    await Supabase.initialize(url: Config.supabaseUrl, publishableKey: Config.supabaseKey);
  }
  runApp(const StxApp());
}

class StxApp extends StatelessWidget {
  const StxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'STX Control de Patio',
      debugShowCheckedModeBanner: false,
      theme: temaStx(Brightness.light),
      darkTheme: temaStx(Brightness.dark),
      home: Config.completa ? const AuthGate() : const _FaltaConfiguracion(),
    );
  }
}

class _FaltaConfiguracion extends StatelessWidget {
  const _FaltaConfiguracion();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Falta la configuración de Supabase.\n\n'
            'Crea app/config.json (copia config.example.json) y ejecuta:\n'
            'flutter run --dart-define-from-file=config.json',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
