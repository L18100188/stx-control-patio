import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/perfil.dart';
import '../widgets/resumen_patio.dart';
import 'accesos_screen.dart';
import 'movimiento_screen.dart';
import 'patio_screen.dart';
import 'pendientes_screen.dart';
import 'reportes_screen.dart';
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

  Future<void> _abrir(Widget pantalla) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => pantalla));
    if (mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final opciones = <_Opcion>[
      if (perfil.puedeOperar) ...[
        _Opcion('Entrada de unidad', Icons.login, 'Caja, trompo y sellos',
            () => _abrir(const MovimientoScreen(tipo: TipoMovimiento.entrada))),
        _Opcion('Salida de unidad', Icons.logout, 'Caja, trompo y sellos',
            () => _abrir(const MovimientoScreen(tipo: TipoMovimiento.salida))),
        _Opcion('Personal', Icons.badge_outlined, 'Entradas y salidas de empleados',
            () => _abrir(AccesosScreen(tipo: TipoAcceso.empleado, perfil: perfil))),
        _Opcion('Visitantes', Icons.engineering_outlined, 'Visitantes y mecánicos',
            () => _abrir(AccesosScreen(tipo: TipoAcceso.visitante, perfil: perfil))),
        _Opcion('Vehículo particular', Icons.directions_car_outlined, 'Conductor y acompañantes',
            () => _abrir(AccesosScreen(tipo: TipoAcceso.vehiculo, perfil: perfil))),
      ],
      _Opcion('Patio', Icons.grid_view, 'Unidades dentro y su estado', () => _abrir(PatioScreen(perfil: perfil))),
      if (perfil.puedeSupervisar)
        _Opcion('Pendientes', Icons.warning_amber, 'Anomalías y conflictos',
            () => _abrir(PendientesScreen(perfil: perfil))),
      if (perfil.puedeVerReportes)
        _Opcion('Reportes', Icons.assessment_outlined, 'Historial y Excel', () => _abrir(const ReportesScreen())),
      if (perfil.rol == Rol.admin)
        _Opcion('Usuarios', Icons.manage_accounts_outlined, 'Guardias y despachadores', () => _abrir(const UsuariosScreen())),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('STX Control de Patio'),
        actions: [
          IconButton(
            tooltip: 'Cerrar sesión',
            icon: const Icon(Icons.logout),
            onPressed: () => _confirmarSalida(context),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Hola, ${perfil.nombre}', style: Theme.of(context).textTheme.titleLarge),
                Text(perfil.rolTexto, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 16),
                ResumenPatio(key: ValueKey(_version)),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, c) => GridView.count(
                    crossAxisCount: c.maxWidth > 600 ? 3 : 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.25,
                    children: [for (final o in opciones) _TarjetaOpcion(o)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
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
    if (ok == true) await Supabase.instance.client.auth.signOut();
  }
}

class _Opcion {
  final String titulo;
  final IconData icono;
  final String descripcion;
  final VoidCallback? onTap; // null = próximamente
  const _Opcion(this.titulo, this.icono, this.descripcion, [this.onTap]);
}

class _TarjetaOpcion extends StatelessWidget {
  final _Opcion opcion;
  const _TarjetaOpcion(this.opcion);

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: opcion.onTap ?? () => ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('${opcion.titulo}: próximamente'))),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(opcion.icono, size: 36, color: tema.colorScheme.primary),
              const SizedBox(height: 8),
              Text(opcion.titulo,
                  textAlign: TextAlign.center,
                  style: tema.textTheme.titleSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Text(opcion.descripcion,
                  textAlign: TextAlign.center,
                  style: tema.textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}
