import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';

/// Personal de taller: mecánicos, eléctricos, ayudantes…
/// No tienen usuario; el jefe de taller o Alexis marcan sus tareas.
class PersonalTallerScreen extends StatefulWidget {
  const PersonalTallerScreen({super.key});

  @override
  State<PersonalTallerScreen> createState() => _PersonalTallerScreenState();
}

class _PersonalTallerScreenState extends State<PersonalTallerScreen> {
  late Future<List<Fila>> _lista = DatosTaller.personal();
  String _buscar = '';
  bool _verBajas = false;

  void _recargar() => setState(() {
        _lista = DatosTaller.personal();
      });

  Future<void> _formulario([Fila? p]) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogoPersonal(datos: p));
    if (ok == true) _recargar();
  }

  Future<void> _opciones(Fila p) async {
    final activo = p['activo'] == true;
    final accion = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (s) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text('${p['nombre']}', style: Theme.of(context).textTheme.titleMedium)),
        ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Editar datos'),
            onTap: () => Navigator.pop(s, 'editar')),
        ListTile(
          leading: Icon(activo ? Icons.person_off_outlined : Icons.person_add_alt,
              color: activo ? Colors.red : Colors.green),
          title: Text(activo ? 'Dar de baja' : 'Reactivar'),
          subtitle: activo ? const Text('Deja de aparecer para asignar tareas; su historial se conserva') : null,
          onTap: () => Navigator.pop(s, 'baja'),
        ),
        const SizedBox(height: 8),
      ]),
    );
    if (!mounted || accion == null) return;
    if (accion == 'editar') return _formulario(p);
    final id = p['id'] as String;
    if (activo) {
      final motivo = await pedirMotivo(context, 'Dar de baja a ${p['nombre']}', ayuda: 'Motivo (renuncia, despido…)');
      if (motivo == null || !mounted) return;
      if (await intentar(context, () => DatosTaller.bajaPersonal(id, motivo), exito: 'Dado de baja')) _recargar();
    } else {
      if (await intentar(context, () => DatosTaller.reactivarPersonal(id), exito: 'Reactivado')) _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Personal de taller'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _formulario(), icon: const Icon(Icons.person_add), label: const Text('Agregar')),
      body: FutureBuilder<List<Fila>>(
        future: _lista,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todos = snap.data!;
          final q = _buscar.trim().toUpperCase();
          final lista = todos
              .where((p) =>
                  (_verBajas || p['activo'] == true) &&
                  (q.isEmpty ||
                      [p['nombre'], p['numero_empleado'], p['especialidad']]
                          .any((x) => (x ?? '').toString().toUpperCase().contains(q))))
              .toList();
          final bajas = todos.where((p) => p['activo'] != true).length;
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.info_outline),
                    title: Text('No necesitan usuario ni teléfono'),
                    subtitle: Text('Taller marca sus tareas desde el tablero. Si alguno quiere ver sus tareas en su teléfono, crea su usuario de mecánico y lígalo aquí.'),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  decoration:
                      const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por nombre o número'),
                  onChanged: (v) => setState(() => _buscar = v),
                ),
                if (bajas > 0)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Mostrar dados de baja ($bajas)'),
                    value: _verBajas,
                    onChanged: (v) => setState(() => _verBajas = v),
                  ),
                const SizedBox(height: 8),
                if (lista.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                        todos.isEmpty ? 'Agrega a los mecánicos y ayudantes del taller.' : 'Nadie coincide.',
                        textAlign: TextAlign.center),
                  ),
                for (final p in lista)
                  Card(
                    child: ListTile(
                      onTap: () => _opciones(p),
                      leading: CircleAvatar(
                        backgroundColor: p['activo'] == true ? const Color(0xFF6D4C41) : Colors.grey,
                        foregroundColor: Colors.white,
                        child: const Icon(Icons.engineering),
                      ),
                      title: Text('${p['nombre']}',
                          style: TextStyle(decoration: p['activo'] == true ? null : TextDecoration.lineThrough)),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(spacing: 6, runSpacing: 4, children: [
                          Text(p['especialidad'] as String? ?? 'Sin especialidad'),
                          if (p['numero_empleado'] != null) Text('· No. ${p['numero_empleado']}'),
                          if (p['telefono'] != null) Text('· ${p['telefono']}'),
                          if (p['perfil_id'] != null) const Etiqueta('Ve sus tareas en la app', Colors.indigo, icono: Icons.phone_android),
                          if (p['activo'] != true) Etiqueta('BAJA: ${p['baja_motivo'] ?? ''}', Colors.grey),
                        ]),
                      ),
                      trailing: const Icon(Icons.more_vert),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DialogoPersonal extends StatefulWidget {
  final Fila? datos;
  const _DialogoPersonal({this.datos});

  @override
  State<_DialogoPersonal> createState() => _DialogoPersonalState();
}

class _DialogoPersonalState extends State<_DialogoPersonal> {
  static const especialidades = ['Mecánico', 'Eléctrico', 'Llantero', 'Hojalatero', 'Soldador', 'Ayudante'];
  final _form = GlobalKey<FormState>();
  late final _nombre = TextEditingController(text: widget.datos?['nombre'] as String?);
  late final _numero = TextEditingController(text: widget.datos?['numero_empleado'] as String?);
  late final _telefono = TextEditingController(text: widget.datos?['telefono'] as String?);
  late final _especialidad = TextEditingController(text: widget.datos?['especialidad'] as String? ?? 'Mecánico');
  late String? _usuario = widget.datos?['perfil_id'] as String?;
  final _usuarios = DatosTaller.usuariosMecanicos();
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in [_nombre, _numero, _telefono, _especialidad]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarPersonal({
        if (widget.datos != null) 'id': widget.datos!['id'],
        'nombre': _nombre.text,
        'numero_empleado': _numero.text,
        'especialidad': _especialidad.text,
        'telefono': _telefono.text,
        'perfil_id': _usuario,
      }),
      exito: 'Guardado',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.datos == null ? 'Agregar personal de taller' : 'Editar personal'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: _nombre,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Nombre *'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _especialidad,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Especialidad'),
              ),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final e in especialidades)
                  ActionChip(label: Text(e), onPressed: () => setState(() => _especialidad.text = e)),
              ]),
              const SizedBox(height: 12),
              TextFormField(
                controller: _numero,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Número de empleado'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _telefono,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Teléfono'),
              ),
              const SizedBox(height: 12),
              FutureBuilder<List<Fila>>(
                future: _usuarios,
                builder: (context, snap) {
                  final lista = snap.data ?? const <Fila>[];
                  // Si su usuario ya no está activo, se muestra igual para poder quitarlo
                  final ids = {for (final u in lista) u['id']};
                  return DropdownButtonFormField<String?>(
                    initialValue: _usuario,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Usuario de la app (opcional)',
                      helperText: 'Solo si quiere ver sus tareas en su teléfono',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('Sin usuario')),
                      for (final u in lista)
                        DropdownMenuItem<String?>(value: '${u['id']}', child: Text('${u['nombre']}')),
                      if (_usuario != null && !ids.contains(_usuario))
                        DropdownMenuItem<String?>(value: _usuario, child: const Text('Usuario inactivo')),
                    ],
                    onChanged: (v) => setState(() => _usuario = v),
                  );
                },
              ),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}
