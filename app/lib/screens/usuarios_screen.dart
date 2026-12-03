import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Administración de guardias y despachadores (solo administrador).
/// Los administradores se crean únicamente desde Supabase.
class UsuariosScreen extends StatefulWidget {
  const UsuariosScreen({super.key});

  @override
  State<UsuariosScreen> createState() => _UsuariosScreenState();
}

class Usuario {
  final String id;
  final String usuario;
  final String nombre;
  final String rol;
  final bool puedeAutorizar;
  final bool activo;

  Usuario.desdeMapa(Map<String, dynamic> m)
      : id = m['id'] as String,
        usuario = m['usuario'] as String? ?? '',
        nombre = m['nombre'] as String? ?? '',
        rol = m['rol'] as String,
        puedeAutorizar = m['puede_autorizar'] as bool? ?? false,
        activo = m['activo'] as bool? ?? false;

  String get rolTexto => switch (rol) {
        'admin' => 'Administrador',
        'despachador' => puedeAutorizar ? 'Despachador (autoriza)' : 'Despachador',
        'caseta' => 'Guardia',
        _ => 'Sin rol',
      };
}

/// Llama a la función del servidor "admin-usuarios".
Future<Map<String, dynamic>> _llamar(Map<String, dynamic> cuerpo) async {
  try {
    final r = await Supabase.instance.client.functions.invoke('admin-usuarios', body: cuerpo);
    return Map<String, dynamic>.from(r.data as Map);
  } on FunctionException catch (e) {
    final d = e.details;
    if (d is Map && d['error'] != null) throw Exception(d['error']);
    if (e.status == 404) throw Exception('Falta instalar la función "admin-usuarios" en Supabase');
    throw Exception('Error ${e.status}: ${e.reasonPhrase ?? d}');
  }
}

String _texto(Object e) => e.toString().replaceFirst('Exception: ', '');

class _UsuariosScreenState extends State<UsuariosScreen> {
  late Future<List<Usuario>> _lista = _cargar();
  bool _verInactivos = false;

  Future<List<Usuario>> _cargar() async {
    final r = await _llamar({'accion': 'listar'});
    return (r['usuarios'] as List).map((m) => Usuario.desdeMapa(Map<String, dynamic>.from(m as Map))).toList();
  }

  void _recargar() => setState(() {
        _lista = _cargar();
      });

  void _aviso(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _crear() async {
    final creado = await showDialog<bool>(context: context, builder: (_) => const _DialogoNuevo());
    if (creado == true) {
      _aviso('Usuario creado');
      _recargar();
    }
  }

  Future<void> _opciones(Usuario u) async {
    if (u.rol == 'admin') {
      _aviso('Los administradores solo se administran desde Supabase');
      return;
    }
    final cambio = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _OpcionesUsuario(u: u),
    );
    if (cambio == true) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Usuarios'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _crear,
        icon: const Icon(Icons.person_add),
        label: const Text('Nuevo usuario'),
      ),
      body: FutureBuilder<List<Usuario>>(
        future: _lista,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_texto(snap.error!))));
          }
          final todos = snap.data!;
          final lista = todos.where((u) => _verInactivos || u.activo).toList()
            ..sort((a, b) {
              const orden = {'admin': 0, 'despachador': 1, 'caseta': 2};
              final c = (orden[a.rol] ?? 3).compareTo(orden[b.rol] ?? 3);
              return c != 0 ? c : a.nombre.compareTo(b.nombre);
            });
          final inactivos = todos.where((u) => !u.activo).length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            children: [
              if (inactivos > 0)
                SwitchListTile(
                  title: Text('Mostrar desactivados ($inactivos)'),
                  value: _verInactivos,
                  onChanged: (v) => setState(() => _verInactivos = v),
                ),
              for (final u in lista)
                Card(
                  child: ListTile(
                    onTap: () => _opciones(u),
                    leading: CircleAvatar(
                      backgroundColor: !u.activo
                          ? Colors.grey
                          : switch (u.rol) { 'admin' => Colors.indigo, 'despachador' => Colors.teal, _ => Colors.orange },
                      foregroundColor: Colors.white,
                      child: Icon(switch (u.rol) {
                        'admin' => Icons.admin_panel_settings,
                        'despachador' => Icons.support_agent,
                        _ => Icons.security,
                      }),
                    ),
                    title: Text(u.nombre, style: TextStyle(decoration: u.activo ? null : TextDecoration.lineThrough)),
                    subtitle: Text('${u.rolTexto} · ${u.usuario}${u.activo ? '' : ' · DESACTIVADO'}'),
                    trailing: u.rol == 'admin' ? const Icon(Icons.lock_outline, size: 18) : const Icon(Icons.chevron_right),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _DialogoNuevo extends StatefulWidget {
  const _DialogoNuevo();

  @override
  State<_DialogoNuevo> createState() => _DialogoNuevoState();
}

class _DialogoNuevoState extends State<_DialogoNuevo> {
  final _form = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _usuario = TextEditingController();
  final _contrasena = TextEditingController();
  String _rol = 'caseta';
  bool _autoriza = false;
  bool _enviando = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_nombre, _usuario, _contrasena]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _enviando = true;
      _error = null;
    });
    try {
      await _llamar({
        'accion': 'crear',
        'nombre': _nombre.text.trim(),
        'usuario': _usuario.text.trim(),
        'contrasena': _contrasena.text,
        'rol': _rol,
        'puede_autorizar': _rol == 'despachador' && _autoriza,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        _enviando = false;
        _error = _texto(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nuevo usuario'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'caseta', label: Text('Guardia'), icon: Icon(Icons.security)),
                    ButtonSegment(value: 'despachador', label: Text('Despachador'), icon: Icon(Icons.support_agent)),
                  ],
                  selected: {_rol},
                  onSelectionChanged: (s) => setState(() => _rol = s.first),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _nombre,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Nombre completo *'),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _usuario,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Usuario *',
                    hintText: 'ej. guardia1 o jperez',
                    helperText: 'Sin espacios ni acentos. Con esto inicia sesión.',
                  ),
                  validator: (v) {
                    final t = (v ?? '').trim();
                    if (t.contains('@')) return null; // correo completo
                    return RegExp(r'^[a-zA-Z0-9._-]{3,40}$').hasMatch(t) ? null : 'De 3 a 40 letras o números, sin espacios';
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _contrasena,
                  decoration: const InputDecoration(labelText: 'Contraseña *', helperText: 'Mínimo 8 caracteres'),
                  validator: (v) => (v ?? '').length < 8 ? 'Mínimo 8 caracteres' : null,
                ),
                if (_rol == 'despachador')
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Puede autorizar o rechazar anomalías'),
                    value: _autoriza,
                    onChanged: (v) => setState(() => _autoriza = v),
                  ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context, false), child: const Text('Cancelar')),
        FilledButton(
          onPressed: _enviando ? null : _guardar,
          child: _enviando
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Crear'),
        ),
      ],
    );
  }
}

class _OpcionesUsuario extends StatefulWidget {
  final Usuario u;
  const _OpcionesUsuario({required this.u});

  @override
  State<_OpcionesUsuario> createState() => _OpcionesUsuarioState();
}

class _OpcionesUsuarioState extends State<_OpcionesUsuario> {
  bool _enviando = false;

  Future<void> _ejecutar(Map<String, dynamic> cuerpo, String exito) async {
    setState(() => _enviando = true);
    try {
      await _llamar(cuerpo);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exito)));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_texto(e))));
    }
  }

  Future<void> _cambiarContrasena() async {
    final c = TextEditingController();
    final nueva = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Nueva contraseña de ${widget.u.nombre}'),
        content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Mínimo 8 caracteres')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Guardar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (nueva == null) return;
    if (nueva.length < 8) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mínimo 8 caracteres')));
      return;
    }
    await _ejecutar({'accion': 'contrasena', 'id': widget.u.id, 'contrasena': nueva}, 'Contraseña cambiada');
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.u;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(u.nombre, style: Theme.of(context).textTheme.titleLarge),
          Text('${u.rolTexto} · usuario: ${u.usuario}'),
          const SizedBox(height: 16),
          if (_enviando) const LinearProgressIndicator(),
          ListTile(
            leading: const Icon(Icons.password),
            title: const Text('Cambiar contraseña'),
            enabled: !_enviando,
            onTap: _cambiarContrasena,
          ),
          if (u.rol == 'caseta')
            ListTile(
              leading: const Icon(Icons.support_agent),
              title: const Text('Cambiar a despachador'),
              enabled: !_enviando,
              onTap: () => _ejecutar({'accion': 'editar', 'id': u.id, 'rol': 'despachador'}, 'Ahora es despachador'),
            )
          else ...[
            SwitchListTile(
              secondary: const Icon(Icons.verified_user),
              title: const Text('Puede autorizar o rechazar anomalías'),
              value: u.puedeAutorizar,
              onChanged: _enviando
                  ? null
                  : (v) => _ejecutar({'accion': 'editar', 'id': u.id, 'puede_autorizar': v},
                      v ? 'Ahora puede autorizar' : 'Ya no puede autorizar'),
            ),
            ListTile(
              leading: const Icon(Icons.security),
              title: const Text('Cambiar a guardia'),
              enabled: !_enviando,
              onTap: () => _ejecutar({'accion': 'editar', 'id': u.id, 'rol': 'caseta'}, 'Ahora es guardia'),
            ),
          ],
          ListTile(
            leading: Icon(u.activo ? Icons.block : Icons.check_circle_outline, color: u.activo ? Colors.red : Colors.green),
            title: Text(u.activo ? 'Desactivar (ya no podrá entrar)' : 'Reactivar'),
            subtitle: u.activo ? const Text('Su historial se conserva') : null,
            enabled: !_enviando,
            onTap: () => _ejecutar({'accion': 'editar', 'id': u.id, 'activo': !u.activo},
                u.activo ? 'Usuario desactivado' : 'Usuario reactivado'),
          ),
        ],
      ),
    );
  }
}
