import 'package:flutter/material.dart';

import 'asignacion.dart';
import 'comun.dart';
import 'datos_taller.dart';

/// Operadores de STX: alta, edición, baja y reactivación.
class OperadoresScreen extends StatefulWidget {
  final bool puedeEditar;
  const OperadoresScreen({super.key, required this.puedeEditar});

  @override
  State<OperadoresScreen> createState() => _OperadoresScreenState();
}

class _OperadoresScreenState extends State<OperadoresScreen> {
  late Future<List<Fila>> _lista = DatosTaller.operadores();
  String _buscar = '';
  bool _verBajas = false;

  void _recargar() => setState(() { _lista = DatosTaller.operadores(); });

  Future<void> _formulario([Fila? o]) async {
    Fila? datos;
    if (o != null) {
      try {
        datos = await DatosTaller.operadorCompleto(o['id'] as String);
      } catch (e) {
        if (mounted) await intentar(context, () => Future.error(e));
        return;
      }
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogoOperador(datos: datos));
    if (ok == true) _recargar();
  }

  Future<void> _opciones(Fila o) async {
    if (!widget.puedeEditar) return;
    final activo = o['activo'] == true;
    final accion = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (s) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text('${o['nombre']}', style: Theme.of(context).textTheme.titleMedium)),
        if (activo)
          ListTile(
            leading: const Icon(Icons.local_shipping_outlined),
            title: Text(o['unidad_asignada'] == null ? 'Asignar unidad' : 'Cambiar unidad (tiene la ${o['unidad_asignada']})'),
            onTap: () => Navigator.pop(s, 'unidad'),
          ),
        ListTile(
            leading: const Icon(Icons.history),
            title: const Text('Historial de unidades'),
            onTap: () => Navigator.pop(s, 'historial')),
        ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Editar datos'),
            onTap: () => Navigator.pop(s, 'editar')),
        ListTile(
          leading: Icon(activo ? Icons.person_off_outlined : Icons.person_add_alt, color: activo ? Colors.red : Colors.green),
          title: Text(activo ? 'Dar de baja' : 'Reactivar'),
          subtitle: activo ? const Text('Deja de aparecer en caseta; su historial se conserva') : null,
          onTap: () => Navigator.pop(s, 'baja'),
        ),
        const SizedBox(height: 8),
      ]),
    );
    if (!mounted || accion == null) return;
    if (accion == 'editar') return _formulario(o);
    if (accion == 'unidad') {
      if (await cambiarUnidadDeOperador(context, o)) _recargar();
      return;
    }
    if (accion == 'historial') {
      return verHistorialAsignaciones(context, operadorId: o['id'] as String, titulo: 'Unidades de ${o['nombre']}');
    }
    final id = o['id'] as String;
    if (activo) {
      final motivo = await pedirMotivo(context, 'Dar de baja a ${o['nombre']}', ayuda: 'Motivo (renuncia, despido…)');
      if (motivo == null || !mounted) return;
      if (await intentar(context, () => DatosTaller.bajaOperador(id, motivo), exito: 'Operador dado de baja')) _recargar();
    } else {
      if (await intentar(context, () => DatosTaller.reactivarOperador(id), exito: 'Operador reactivado')) _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Operadores de STX'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: widget.puedeEditar
          ? FloatingActionButton.extended(
              onPressed: () => _formulario(), icon: const Icon(Icons.person_add), label: const Text('Nuevo operador'))
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _lista,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todos = snap.data!;
          final q = _buscar.trim().toUpperCase();
          final lista = todos
              .where((o) =>
                  (_verBajas || o['activo'] == true) &&
                  (q.isEmpty ||
                      [o['nombre'], o['numero_empleado'], o['telefono']]
                          .any((x) => (x ?? '').toString().toUpperCase().contains(q))))
              .toList();
          final bajas = todos.where((o) => o['activo'] != true).length;
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                TextField(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por nombre o número'),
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
                    child: Text(todos.isEmpty ? 'Aún no hay operadores registrados.' : 'Ningún operador coincide.',
                        textAlign: TextAlign.center),
                  ),
                for (final o in lista)
                  Card(
                    child: ListTile(
                      onTap: () => _opciones(o),
                      leading: CircleAvatar(
                        backgroundColor: o['activo'] == true ? const Color(0xFF00838F) : Colors.grey,
                        foregroundColor: Colors.white,
                        child: const Icon(Icons.person),
                      ),
                      title: Text('${o['nombre']}',
                          style: TextStyle(decoration: o['activo'] == true ? null : TextDecoration.lineThrough)),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Wrap(spacing: 6, runSpacing: 4, children: [
                          if (o['unidad_asignada'] != null)
                            Etiqueta('Unidad ${o['unidad_asignada']}', const Color(0xFF1565C0), icono: Icons.local_shipping)
                          else if (o['activo'] == true)
                            const Etiqueta('Sin unidad', Colors.grey, icono: Icons.link_off),
                          Text('No. ${o['numero_empleado'] ?? '—'}'),
                          if (o['telefono'] != null) Text('· ${o['telefono']}'),
                          if (o['activo'] != true) Etiqueta('BAJA: ${o['baja_motivo'] ?? ''}', Colors.grey),
                          if (o['activo'] == true && o['estado_licencia'] != 'vigente')
                            Etiqueta(
                              o['estado_licencia'] == 'sin_fecha'
                                  ? 'Licencia sin fecha'
                                  : 'Licencia ${o['estado_licencia'] == 'vencida' ? 'vencida' : 'por vencer'}',
                              colorEstadoDocumento(o['estado_licencia'] as String?),
                              icono: Icons.badge_outlined,
                            ),
                          if (o['ultima_unidad'] != null && o['unidad_asignada'] == null)
                            Text('· Última unidad ${o['ultima_unidad']} (${fechaCorta(o['ultimo_movimiento_fecha'] as String?)})'),
                        ]),
                      ),
                      trailing: widget.puedeEditar ? const Icon(Icons.more_vert) : null,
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

class _DialogoOperador extends StatefulWidget {
  final Fila? datos;
  const _DialogoOperador({this.datos});

  @override
  State<_DialogoOperador> createState() => _DialogoOperadorState();
}

class _DialogoOperadorState extends State<_DialogoOperador> {
  final _form = GlobalKey<FormState>();
  late final _nombre = TextEditingController(text: widget.datos?['nombre'] as String?);
  late final _numero = TextEditingController(text: widget.datos?['numero_empleado'] as String?);
  late final _telefono = TextEditingController(text: widget.datos?['telefono'] as String?);
  late final _licencia = TextEditingController(text: widget.datos?['licencia'] as String?);
  late String? _vence = widget.datos?['licencia_vence'] as String?;
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in [_nombre, _numero, _telefono, _licencia]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarOperador({
        if (widget.datos != null) 'id': widget.datos!['id'],
        'nombre': _nombre.text,
        'numero_empleado': _numero.text,
        'telefono': _telefono.text,
        'licencia': _licencia.text,
        'licencia_vence': _vence,
      }),
      exito: 'Operador guardado',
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
    String? obligatorio(String? v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null;
    return AlertDialog(
      title: Text(widget.datos == null ? 'Nuevo operador' : 'Editar operador'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: _nombre,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Nombre completo *'),
                validator: obligatorio,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _numero,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                    labelText: 'Número de empleado *', helperText: 'Con esto entrará a la app de operadores'),
                validator: obligatorio,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _telefono,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Teléfono'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _licencia,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Número de licencia federal'),
              ),
              const SizedBox(height: 12),
              CampoFecha(etiqueta: 'Vigencia de la licencia', valor: _vence, alCambiar: (v) => setState(() => _vence = v)),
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
