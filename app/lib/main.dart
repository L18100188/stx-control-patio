import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'data/cola.dart';
import 'data/push.dart';
import 'screens/auth_gate.dart';
import 'screens/reporte_falla_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Config.completa) {
    await Supabase.initialize(url: Config.supabaseUrl, publishableKey: Config.supabaseKey);
    // Registros guardados sin señal: se reenvían solos
    await ColaEnvios.instancia.iniciar();
    // Notificaciones en el teléfono (si la app trae la configuración de Firebase)
    await Push.iniciar();
  }
  runApp(const StxApp());
}

class StxApp extends StatelessWidget {
  const StxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'STX Control de Patio',
      scaffoldMessengerKey: Push.mensajes,
      debugShowCheckedModeBanner: false,
      // Respeta el tamaño de letra del teléfono, con un máximo para no romper el diseño
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.85, maxScaleFactor: 1.25)),
          child: child!,
        );
      },
      locale: const Locale('es', 'MX'),
      supportedLocales: const [Locale('es', 'MX'), Locale('es')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: temaStx(Brightness.light),
      darkTheme: temaStx(Brightness.dark),
      // Link para operadores (…/?reportar): reporte de falla sin cuenta
      home: !Config.completa
          ? const _FaltaConfiguracion()
          : kIsWeb && Uri.base.queryParameters.containsKey('reportar')
              ? const ReporteFallaScreen()
              : const AuthGate(),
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
