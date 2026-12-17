import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';

const girosProveedor = ['Taller externo', 'Refaccionaria', 'Llantera', 'Grúa', 'Eléctrico', 'Hojalatería y pintura', 'Otro'];

/// Proveedores de taller (talleres externos, refaccionarias, llanteras…).
class ProveedoresScreen extends StatefulWidget {
  final bool puedeEditar;
  const ProveedoresScreen({super.key, required this.puedeEditar});

  @override
  State<ProveedoresScreen> createState() => _ProveedoresScreenState();
}

class _ProveedoresScreenState extends State<ProveedoresScreen> {
  late Future<List<Fila>> _lista = DatosTaller.proveedores();
  String _buscar = '';
  bool _verInactivos = false;

  void _recargar() => setState(() { _lista = DatosTaller.proveedores(); });

  Future<void> _formulario([Fila? p]) async {
    if (!widget.puedeEditar) return;
    final ok = await showDialog<bool>(context: context, builder: (_) => _DialogoProveedor(datos: p));
    if (ok == true) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Proveedores'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      floatingActionButton: widget.puedeEditar
          ? FloatingActionButton.extended(
              onPressed: () => _formulario(), icon: const Icon(Icons.add_business), label: const Text('Nuevo proveedor'))
          : null,
      body: FutureBuilder<List<Fila>>(
        future: _lista,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final todos = snap.data!;
          final q = _buscar.trim().toUpperCase();
          final lista = todos
              .where((p) =>
                  (_verInactivos || p['activo'] == true) &&
                  (q.isEmpty ||
                      [p['nombre'], p['rfc'], p['giro'], p['contacto']]
                          .any((x) => (x ?? '').toString().toUpperCase().contains(q))))
              .toList();
          final inactivos = todos.where((p) => p['activo'] != true).length;
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                TextField(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar por nombre, RFC o giro'),
                  onChanged: (v) => setState(() => _buscar = v),
                ),
                if (inactivos > 0)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Mostrar inactivos ($inactivos)'),
                    value: _verInactivos,
                    onChanged: (v) => setState(() => _verInactivos = v),
                  ),
                const SizedBox(height: 8),
                if (lista.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(todos.isEmpty ? 'Aún no hay proveedores registrados.' : 'Ningún proveedor coincide.',
                        textAlign: TextAlign.center),
                  ),
                for (final p in lista)
                  Card(
                    child: ListTile(
                      onTap: widget.puedeEditar ? () => _formulario(p) : null,
                      leading: CircleAvatar(
                        backgroundColor: p['activo'] == true ? const Color(0xFF5D4037) : Colors.grey,
                        foregroundColor: Colors.white,
                        child: const Icon(Icons.storefront_outlined),
                      ),
                      title: Text('${p['nombre']}',
                          style: TextStyle(decoration: p['activo'] == true ? null : TextDecoration.lineThrough)),
                      subtitle: Text([
                        if (p['giro'] != null) p['giro'],
                        if (p['rfc'] != null) 'RFC ${p['rfc']}',
                        if (p['contacto'] != null) p['contacto'],
                        if (p['telefono'] != null) p['telefono'],
                      ].join(' · ')),
                      trailing: widget.puedeEditar ? const Icon(Icons.chevron_right) : null,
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

class _DialogoProveedor extends StatefulWidget {
  final Fila? datos;
  const _DialogoProveedor({this.datos});

  @override
  State<_DialogoProveedor> createState() => _DialogoProveedorState();
}

class _DialogoProveedorState extends State<_DialogoProveedor> {
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{};
  late String? _giro = widget.datos?['giro'] as String?;
  late bool _activo = widget.datos?['activo'] as bool? ?? true;
  bool _enviando = false;

  TextEditingController _campo(String k) =>
      _c.putIfAbsent(k, () => TextEditingController(text: widget.datos?[k] as String? ?? ''));

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarProveedor({
        if (widget.datos != null) 'id': widget.datos!['id'],
        for (final k in ['nombre', 'rfc', 'contacto', 'telefono', 'correo', 'notas']) k: _campo(k).text,
        'giro': _giro,
        'activo': _activo,
      }),
      exito: 'Proveedor guardado',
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
    final giros = {...girosProveedor, ?_giro};
    Widget campo(String k, String etiqueta, {String? Function(String?)? validar, TextInputType? teclado, bool mayus = false}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
            controller: _campo(k),
            decoration: InputDecoration(labelText: etiqueta),
            validator: validar,
            keyboardType: teclado,
            textCapitalization: mayus ? TextCapitalization.characters : TextCapitalization.sentences,
          ),
        );
    return AlertDialog(
      title: Text(widget.datos == null ? 'Nuevo proveedor' : 'Editar proveedor'),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              campo('nombre', 'Nombre o razón social *', validar: (v) => (v ?? '').trim().isEmpty ? 'Obligatorio' : null),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: DropdownButtonFormField<String>(
                  initialValue: _giro,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Giro'),
                  items: [for (final g in giros) DropdownMenuItem(value: g, child: Text(g))],
                  onChanged: (v) => setState(() => _giro = v),
                ),
              ),
              campo('rfc', 'RFC', mayus: true, validar: (v) {
                final t = (v ?? '').trim().toUpperCase();
                if (t.isEmpty) return null;
                return RegExp(r'^[A-Z&Ñ]{3,4}[0-9]{6}[A-Z0-9]{3}$').hasMatch(t) ? null : 'RFC no válido';
              }),
              campo('contacto', 'Contacto'),
              campo('telefono', 'Teléfono', teclado: TextInputType.phone),
              campo('correo', 'Correo', teclado: TextInputType.emailAddress),
              campo('notas', 'Notas'),
              if (widget.datos != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Activo'),
                  value: _activo,
                  onChanged: (v) => setState(() => _activo = v),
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
