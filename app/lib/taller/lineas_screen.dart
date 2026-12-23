import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';

/// Los grupos de líneas y lo que significa cada uno.
class _Grupo {
  final String clave;
  final String titulo;
  final String ayuda;
  final IconData icono;
  final Color color;
  const _Grupo(this.clave, this.titulo, this.ayuda, this.icono, this.color);
}

const _grupos = [
  _Grupo('propia', 'Propias', 'Viaje propio: taller decide la reparación', Icons.home_work_outlined, Color(0xFF1565C0)),
  _Grupo('excepcion', 'Excepciones', 'Aparecen en caseta; la reparación la autoriza su línea', Icons.star_outline,
      Color(0xFF6A1B9A)),
  _Grupo('permisionario', 'Permisionarios', 'Aparecen en caseta; la reparación la autoriza el permisionario',
      Icons.badge_outlined, Color(0xFFEF6C00)),
  _Grupo('otra', 'No aparecen en caseta', 'El guardia las escribe a mano con «OTRA»', Icons.visibility_off_outlined,
      Color(0xFF757575)),
];

_Grupo _grupoDe(String? clave) => _grupos.firstWhere((g) => g.clave == clave, orElse: () => _grupos.last);

/// Taller decide qué líneas ve el guardia y quién autoriza las reparaciones.
class LineasCasetaScreen extends StatefulWidget {
  const LineasCasetaScreen({super.key});

  @override
  State<LineasCasetaScreen> createState() => _LineasCasetaScreenState();
}

class _LineasCasetaScreenState extends State<LineasCasetaScreen> {
  late Future<List<Fila>> _datos = DatosTaller.lineasTaller();
  final _busqueda = TextEditingController();
  bool _guardando = false;

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  void _recargar() => setState(() {
        _datos = DatosTaller.lineasTaller();
      });

  /// Guarda los tres grupos con la línea movida al grupo nuevo.
  Future<void> _mover(List<Fila> lineas, Fila linea, String grupo) async {
    List<String> de(String g) => [
          for (final l in lineas)
            if ((l['id'] == linea['id'] ? grupo : l['grupo']) == g) l['id'] as String,
        ];
    setState(() => _guardando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.guardarLineasCaseta(de('propia'), de('excepcion'), de('permisionario')),
      exito: '${linea['nombre']}: ${_grupoDe(grupo).titulo.toLowerCase()}',
    );
    if (!mounted) return;
    setState(() => _guardando = false);
    if (ok) _recargar();
  }

  Future<void> _opciones(List<Fila> lineas, Fila linea) async {
    final principal = linea['principal'] == true;
    final r = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            title: Text('${linea['nombre']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            subtitle: Text(principal ? 'Línea principal: siempre es propia' : '¿En qué grupo va?'),
          ),
          for (final g in _grupos)
            ListTile(
              enabled: !principal || g.clave == 'propia',
              leading: Icon(g.icono, color: g.color),
              title: Text(g.titulo),
              subtitle: Text(g.ayuda),
              trailing: linea['grupo'] == g.clave ? Icon(Icons.check_circle, color: g.color) : null,
              onTap: linea['grupo'] == g.clave ? null : () => Navigator.pop(c, g.clave),
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Cambiar el nombre'),
            onTap: () => Navigator.pop(c, 'renombrar'),
          ),
        ]),
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'renombrar') {
      final nombre = await pedirMotivo(context, 'Nombre de ${linea['nombre']}', ayuda: 'Nombre nuevo');
      if (nombre == null || !mounted) return;
      if (await intentar(context, () => DatosTaller.renombrarLinea(linea['id'] as String, nombre), exito: 'Nombre cambiado')) {
        _recargar();
      }
    } else {
      await _mover(lineas, linea, r);
    }
  }

  Future<void> _agregar() async {
    final nombre = TextEditingController();
    var grupo = 'excepcion';
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Agregar línea'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: nombre,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Nombre de la línea o del permisionario *'),
            ),
            const SizedBox(height: 16),
            RadioGroup<String>(
              groupValue: grupo,
              onChanged: (v) => set(() => grupo = v!),
              child: Column(children: [
                for (final g in _grupos.take(3))
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: g.clave,
                    title: Text(g.titulo),
                    subtitle: Text(g.ayuda),
                    secondary: Icon(g.icono, color: g.color),
                  ),
              ]),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () {
                if (nombre.text.trim().isNotEmpty) Navigator.pop(d, true);
              },
              child: const Text('Agregar'),
            ),
          ],
        ),
      ),
    );
    final texto = nombre.text.trim();
    Future.delayed(const Duration(seconds: 1), nombre.dispose);
    if (ok != true || !mounted) return;
    if (await intentar(context, () => DatosTaller.agregarLineaCaseta(texto, grupo), exito: 'Línea agregada')) {
      _recargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Líneas de caseta'),
        bottom: _guardando ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _agregar,
        icon: const Icon(Icons.add),
        label: const Text('Agregar línea'),
      ),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final lineas = snap.data!;
          final q = _busqueda.text.trim().toLowerCase();
          final visibles = lineas.where((l) => '${l['nombre']}'.toLowerCase().contains(q)).toList();
          return Angosto(
            ancho: 820,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                Card(
                  color: tema.colorScheme.primaryContainer.withValues(alpha: 0.35),
                  child: const Padding(
                    padding: EdgeInsets.all(14),
                    child: Text(
                      'El guardia ve en entradas y salidas las propias, las excepciones y los permisionarios '
                      '(línea transportista y línea dueña de la caja). Cualquier otra la escribe a mano.\n\n'
                      'En taller cuenta la línea transportista del viaje: si es propia, taller decide; '
                      'si no, para aceptar la solicitud se anota quién de esa línea autorizó.\n\n'
                      'Toca una línea para cambiarla de grupo o de nombre.',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _busqueda,
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Buscar línea'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                for (final g in _grupos) _seccion(g, lineas, visibles.where((l) => _grupoDe(l['grupo'] as String?) == g).toList()),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _seccion(_Grupo g, List<Fila> todas, List<Fila> lineas) {
    final tema = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          CircleAvatar(radius: 16, backgroundColor: g.color.withValues(alpha: 0.15), child: Icon(g.icono, size: 18, color: g.color)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${g.titulo} (${lineas.length})', style: tema.textTheme.titleMedium?.copyWith(color: g.color)),
              Text(g.ayuda, style: tema.textTheme.bodySmall),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        if (lineas.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 4, 0, 4),
            child: Text('Ninguna', style: tema.textTheme.bodySmall?.copyWith(color: Colors.grey)),
          )
        else
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (final (i, l) in lineas.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: 16),
                ListTile(
                  dense: true,
                  title: Text('${l['nombre']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text([
                    if (l['principal'] == true) 'Principal',
                    '${l['movimientos'] ?? 0} movimientos',
                    if ((l['unidades'] as num? ?? 0) > 0) '${l['unidades']} unidades registradas',
                  ].join(' · ')),
                  trailing: l['principal'] == true ? const Icon(Icons.lock_outline, size: 18) : const Icon(Icons.more_vert),
                  onTap: _guardando ? null : () => _opciones(todas, l),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}
