import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Administración de usuarios. El administrador maneja caseta y taller;
/// el personal de taller (jefe y asistente) solo a los mecánicos.
/// Los administradores se crean únicamente desde Supabase.
class UsuariosScreen extends StatefulWidget {
  final bool soloMecanicos;
  const UsuariosScreen({super.key, this.soloMecanicos = false});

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
  final List<String> modulos;

  Usuario.desdeMapa(Map<String, dynamic> m)
      : id = m['id'] as String,
        usuario = m['usuario'] as String? ?? '',
        nombre = m['nombre'] as String? ?? '',
        rol = m['rol'] as String,
        puedeAutorizar = m['puede_autorizar'] as bool? ?? false,
        activo = m['activo'] as bool? ?? false,
        modulos = [for (final x in (m['modulos'] as List?) ?? const []) x.toString()];

  bool get conTaller => modulos.contains('taller');
  bool get conDiesel => modulos.contains('diesel');
  String? get puestoOps => modulos.where((m) => m.startsWith('ops_')).firstOrNull;

  /// Módulos con el puesto de operaciones cambiado (solo uno a la vez).
  List<String> modulosConPuesto(String? p) => [...modulos.where((x) => !x.startsWith('ops_')), ?p];

  /// Módulos con uno cambiado.
  List<String> modulosCon(String m, bool si) => [...modulos.where((x) => x != m), if (si) m];

  String get rolTexto => switch (rol) {
        'admin' => 'Administrador',
        'despachador' => puedeAutorizar ? 'Despachador (autoriza)' : 'Despachador',
        'direccion' => 'Director(a)',
        'gerencia' => 'Gerencia',
        _ => rolesUsuario[rol] ?? 'Sin rol',
      } +
      (conTaller && !rolesConTaller.contains(rol) ? ' + Taller' : '') +
      (conDiesel && !rolesConDiesel.contains(rol) ? ' + Diésel' : '') +
      (puestoOps != null && !rolesSinPuesto.contains(rol) ? ' + ${puestosOps[puestoOps]}' : '');
}

/// Puestos de operaciones (un módulo por puesto).
const puestosOps = {
  'ops_americano': 'Despacho americano',
  'ops_nacional': 'Despacho nacional',
  'ops_supervisor': 'Supervisor de operaciones',
  'ops_manager': 'Manager de operaciones',
  'ops_servicio': 'Servicio a cliente',
  'ops_consulta': 'Operaciones (consulta)',
};

/// Puestos para un despachador: es obligatorio elegir uno.
const puestosDespachador = ['ops_americano', 'ops_nacional', 'ops_supervisor', 'ops_manager', 'ops_servicio'];

/// Roles que no llevan puesto de operaciones (ya lo ven todo o no aplica).
const rolesSinPuesto = {'admin', 'direccion', 'mecanico', 'caseta'};

/// Roles que el administrador asigna desde la app.
const rolesUsuario = {
  'caseta': 'Guardia',
  'despachador': 'Despachador',
  'consulta': 'Consulta',
  'taller': 'Taller (jefe o asistente)',
  'direccion': 'Director(a) · como admin',
  'mecanico': 'Mecánico',
};

/// Roles que ya traen el módulo de taller.
const rolesConTaller = {'taller', 'direccion', 'gerencia', 'mecanico'};

/// Roles que ya traen diésel (o que no pueden tenerlo, como el mecánico).
const rolesConDiesel = {'admin', 'taller', 'direccion', 'mecanico'};

IconData iconoRol(String rol) => switch (rol) {
      'admin' => Icons.admin_panel_settings,
      'despachador' => Icons.support_agent,
      'consulta' => Icons.visibility,
      'taller' => Icons.build_circle_outlined,
      'direccion' => Icons.workspace_premium_outlined,
      'gerencia' => Icons.insights_outlined,
      'mecanico' => Icons.handyman_outlined,
      _ => Icons.security,
    };

Color colorRol(String rol) => switch (rol) {
      'admin' => Colors.indigo,
      'despachador' => Colors.teal,
      'caseta' => Colors.orange,
      'taller' || 'mecanico' => const Color(0xFF5D4037),
      'direccion' || 'gerencia' => const Color(0xFF6A1B9A),
      _ => Colors.blueGrey,
    };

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
  bool _mosaico = false;
  String? _filtroRol;
  String _buscar = '';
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
    final creado = await showDialog<bool>(
        context: context, builder: (_) => _DialogoNuevo(soloMecanicos: widget.soloMecanicos));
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
      builder: (_) => _OpcionesUsuario(u: u, esAdmin: !widget.soloMecanicos),
    );
    if (cambio == true) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.soloMecanicos ? 'Mecánicos' : 'Usuarios'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _crear,
        icon: const Icon(Icons.person_add),
        label: Text(widget.soloMecanicos ? 'Nuevo mecánico' : 'Nuevo usuario'),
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
          const orden = ['admin', 'direccion', 'gerencia', 'despachador', 'caseta', 'taller', 'mecanico', 'consulta'];
          int i(String r) => orden.contains(r) ? orden.indexOf(r) : 99;
          final q = _buscar.trim().toLowerCase();
          final lista = todos
              .where((u) => (_verInactivos || u.activo) && (_filtroRol == null || u.rol == _filtroRol))
              .where((u) => q.isEmpty || '${u.nombre} ${u.usuario} ${u.rolTexto}'.toLowerCase().contains(q))
              .toList()
            ..sort((a, b) {
              final c = i(a.rol).compareTo(i(b.rol));
              return c != 0 ? c : a.nombre.compareTo(b.nombre);
            });
          final inactivos = todos.where((u) => !u.activo).length;
          final roles = {for (final u in todos) u.rol}.toList()..sort((a, b) => i(a).compareTo(i(b)));
          final grupos = <String, List<Usuario>>{};
          for (final u in lista) {
            grupos.putIfAbsent(u.rol, () => []).add(u);
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            children: [
              Row(children: [
                Expanded(
                  child: TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar nombre o usuario', isDense: true),
                    onChanged: (v) => setState(() => _buscar = v),
                  ),
                ),
                const SizedBox(width: 8),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.view_list), tooltip: 'Lista'),
                    ButtonSegment(value: true, icon: Icon(Icons.grid_view), tooltip: 'Mosaico'),
                  ],
                  selected: {_mosaico},
                  onSelectionChanged: (v) => setState(() => _mosaico = v.first),
                ),
              ]),
              if (!widget.soloMecanicos && roles.length > 1) ...[
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                          label: Text('Todos (${todos.where((u) => _verInactivos || u.activo).length})'),
                          selected: _filtroRol == null,
                          onSelected: (_) => setState(() => _filtroRol = null)),
                    ),
                    for (final r in roles)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          avatar: Icon(iconoRol(r), size: 18),
                          label: Text('${_nombreRol(r)} (${todos.where((u) => u.rol == r && (_verInactivos || u.activo)).length})'),
                          selected: _filtroRol == r,
                          onSelected: (_) => setState(() => _filtroRol = _filtroRol == r ? null : r),
                        ),
                      ),
                  ]),
                ),
              ],
              if (inactivos > 0)
                SwitchListTile(
                  title: Text('Mostrar desactivados ($inactivos)'),
                  value: _verInactivos,
                  onChanged: (v) => setState(() => _verInactivos = v),
                ),
              if (lista.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(widget.soloMecanicos ? 'Aún no hay mecánicos registrados.' : 'Sin usuarios.',
                      textAlign: TextAlign.center),
                ),
              for (final e in grupos.entries) ...[
                if (!widget.soloMecanicos)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                    child: Text('${_nombreRol(e.key)} · ${e.value.length}', style: Theme.of(context).textTheme.titleSmall),
                  ),
                if (_mosaico)
                  Wrap(spacing: 8, runSpacing: 8, children: [for (final u in e.value) _Mosaico(u: u, alTocar: () => _opciones(u))])
                else
                  for (final u in e.value)
                    Card(
                      child: ListTile(
                        onTap: () => _opciones(u),
                        leading: CircleAvatar(
                          backgroundColor: !u.activo ? Colors.grey : colorRol(u.rol),
                          foregroundColor: Colors.white,
                          child: Icon(iconoRol(u.rol)),
                        ),
                        title: Text(u.nombre, style: TextStyle(decoration: u.activo ? null : TextDecoration.lineThrough)),
                        subtitle: Text('${u.rolTexto} · ${u.usuario}${u.activo ? '' : ' · DESACTIVADO'}'),
                        trailing: u.rol == 'admin' ? const Icon(Icons.lock_outline, size: 18) : const Icon(Icons.chevron_right),
                      ),
                    ),
              ],
            ],
          );
        },
      ),
    );
  }
}

String _nombreRol(String r) => switch (r) {
      'admin' => 'Administradores',
      'direccion' => 'Dirección',
      'gerencia' => 'Gerencia',
      'despachador' => 'Despachadores',
      'caseta' => 'Guardias',
      'taller' => 'Taller',
      'mecanico' => 'Mecánicos',
      'consulta' => 'Consulta',
      _ => r,
    };

class _Mosaico extends StatelessWidget {
  final Usuario u;
  final VoidCallback alTocar;
  const _Mosaico({required this.u, required this.alTocar});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 168,
      height: 150,
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(children: [
              CircleAvatar(
                backgroundColor: !u.activo ? Colors.grey : colorRol(u.rol),
                foregroundColor: Colors.white,
                child: Icon(iconoRol(u.rol)),
              ),
              const SizedBox(height: 6),
              Text(u.nombre,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, decoration: u.activo ? null : TextDecoration.lineThrough)),
              const Spacer(),
              Text(u.rolTexto,
                  maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DialogoNuevo extends StatefulWidget {
  final bool soloMecanicos;
  const _DialogoNuevo({this.soloMecanicos = false});

  @override
  State<_DialogoNuevo> createState() => _DialogoNuevoState();
}

class _DialogoNuevoState extends State<_DialogoNuevo> {
  final _form = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _usuario = TextEditingController();
  final _contrasena = TextEditingController();
  late String _rol = widget.soloMecanicos ? 'mecanico' : 'caseta';
  bool _autoriza = false;
  bool _conTaller = false;
  bool _conDiesel = false;
  String? _puesto;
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
        if (!widget.soloMecanicos && !rolesConTaller.contains(_rol)) 'modulos': [
          if (_conTaller) 'taller',
          if (_conDiesel) 'diesel',
          if (_puesto != null && !rolesSinPuesto.contains(_rol)) _puesto!,
        ],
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
      title: Text(widget.soloMecanicos ? 'Nuevo mecánico' : 'Nuevo usuario'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!widget.soloMecanicos) ...[
                  DropdownButtonFormField<String>(
                    initialValue: _rol,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Rol'),
                    items: [
                      for (final e in rolesUsuario.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Row(children: [Icon(iconoRol(e.key), size: 20), const SizedBox(width: 8), Text(e.value)]),
                        ),
                    ],
                    onChanged: (v) => setState(() => _rol = v!),
                  ),
                  const SizedBox(height: 16),
                ],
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
                if (!widget.soloMecanicos && !rolesConTaller.contains(_rol))
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('También ve el módulo de taller'),
                    value: _conTaller,
                    onChanged: (v) => setState(() => _conTaller = v),
                  ),
                if (!widget.soloMecanicos && !rolesConDiesel.contains(_rol))
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Captura cargas de diésel'),
                    value: _conDiesel,
                    onChanged: (v) => setState(() => _conDiesel = v),
                  ),
                if (!widget.soloMecanicos && !rolesSinPuesto.contains(_rol) && !rolesConTaller.contains(_rol))
                  DropdownButtonFormField<String?>(
                    key: ValueKey('puesto-$_rol'),
                    initialValue: _rol == 'despachador' && !puestosDespachador.contains(_puesto) ? null : _puesto,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: _rol == 'despachador' ? 'Tipo de despachador *' : 'Puesto en operaciones'),
                    items: [
                      if (_rol != 'despachador') const DropdownMenuItem(value: null, child: Text('Ninguno')),
                      for (final e in puestosOps.entries)
                        if (_rol != 'despachador' || puestosDespachador.contains(e.key))
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    validator: (v) => _rol == 'despachador' && v == null ? 'Elige el tipo de despachador' : null,
                    onChanged: (v) => setState(() => _puesto = v),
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
  final bool esAdmin;
  const _OpcionesUsuario({required this.u, required this.esAdmin});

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

  Future<void> _cambiarRol() async {
    final nuevo = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text('Rol de ${widget.u.nombre}'),
        children: [
          for (final e in rolesUsuario.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, e.key),
              child: Row(children: [
                Icon(iconoRol(e.key), size: 20),
                const SizedBox(width: 12),
                Expanded(child: Text(e.value)),
                if (e.key == widget.u.rol) const Icon(Icons.check, size: 18),
              ]),
            ),
        ],
      ),
    );
    if (nuevo == null || nuevo == widget.u.rol) return;
    await _ejecutar({'accion': 'editar', 'id': widget.u.id, 'rol': nuevo}, 'Ahora es ${rolesUsuario[nuevo]}');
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
          if (widget.esAdmin)
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: const Text('Cambiar rol'),
              subtitle: Text(u.rolTexto),
              enabled: !_enviando,
              onTap: _cambiarRol,
            ),
          if (widget.esAdmin && u.rol == 'despachador')
            SwitchListTile(
              secondary: const Icon(Icons.verified_user),
              title: const Text('Puede autorizar o rechazar anomalías'),
              value: u.puedeAutorizar,
              onChanged: _enviando
                  ? null
                  : (v) => _ejecutar({'accion': 'editar', 'id': u.id, 'puede_autorizar': v},
                      v ? 'Ahora puede autorizar' : 'Ya no puede autorizar'),
            ),
          if (widget.esAdmin && !rolesConTaller.contains(u.rol))
            SwitchListTile(
              secondary: const Icon(Icons.build_circle_outlined),
              title: const Text('También ve el módulo de taller'),
              value: u.conTaller,
              onChanged: _enviando
                  ? null
                  : (v) => _ejecutar({'accion': 'editar', 'id': u.id, 'modulos': u.modulosCon('taller', v)},
                      v ? 'Ahora ve el módulo de taller' : 'Ya no ve el módulo de taller'),
            ),
          if (widget.esAdmin && !rolesConDiesel.contains(u.rol))
            SwitchListTile(
              secondary: const Icon(Icons.local_gas_station_outlined),
              title: const Text('Captura cargas de diésel'),
              subtitle: const Text('Por ejemplo, el guardia o el encargado de la bomba'),
              value: u.conDiesel,
              onChanged: _enviando
                  ? null
                  : (v) => _ejecutar({'accion': 'editar', 'id': u.id, 'modulos': u.modulosCon('diesel', v)},
                      v ? 'Ahora captura diésel' : 'Ya no captura diésel'),
            ),
          if (widget.esAdmin && !rolesSinPuesto.contains(u.rol))
            ListTile(
              leading: const Icon(Icons.route_outlined),
              title: Text(u.rol == 'despachador' ? 'Tipo de despachador' : 'Puesto en operaciones'),
              subtitle: Text(puestosOps[u.puestoOps] ?? (u.rol == 'despachador' ? 'Sin elegir: elige uno' : 'Ninguno'),
                  style: u.rol == 'despachador' && u.puestoOps == null ? const TextStyle(color: Colors.red) : null),
              enabled: !_enviando,
              trailing: PopupMenuButton<String>(
                enabled: !_enviando,
                onSelected: (v) {
                  final p = v == 'ninguno' ? null : v;
                  _ejecutar({'accion': 'editar', 'id': u.id, 'modulos': u.modulosConPuesto(p)},
                      p == null ? 'Sin puesto en operaciones' : 'Ahora es ${puestosOps[p]}');
                },
                itemBuilder: (_) => [
                  if (u.rol != 'despachador') const PopupMenuItem(value: 'ninguno', child: Text('Ninguno')),
                  for (final e in puestosOps.entries)
                    if (u.rol != 'despachador' || puestosDespachador.contains(e.key))
                      PopupMenuItem(value: e.key, child: Text(e.value)),
                ],
              ),
            ),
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
