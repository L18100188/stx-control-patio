import 'package:flutter/material.dart';

import '../data/repositorio.dart';

/// Una opción de las listas de caseta (lo que registró taller o eligió el administrador).
class OpcionCaseta {
  final String id;
  final String nombre;
  final String? detalle;
  final String? empresaId;
  final String? seccion; // encabezado del grupo en la lista (ej. 'Permisionarios')
  const OpcionCaseta(this.id, this.nombre, {this.detalle, this.empresaId, this.seccion});

  ItemCatalogo get item => ItemCatalogo(id, nombre, empresaId: empresaId);
}

/// Un valor escrito a mano (no está en la lista): id vacío.
bool esEscritoAMano(ItemCatalogo? v) => v != null && v.id.isEmpty;

/// Campo que abre la lista con búsqueda. Lo que no está en la lista se escribe a mano
/// ("OTRO") y no se agrega a ningún catálogo.
class SelectorCaseta extends StatelessWidget {
  final String etiqueta;
  final List<OpcionCaseta> opciones;
  final ItemCatalogo? valor;
  final ValueChanged<ItemCatalogo?> onCambio;
  final bool obligatorio;
  final String? errorTexto;
  final String textoOtro; // ej. 'OTRA línea (escribir)'
  final String ayudaOtro; // ej. 'Se escribe solo en este registro'
  final String? primeroEmpresaId; // ordena primero las opciones de esa empresa
  final IconData icono;
  final String? bloqueadoPor; // si trae texto, el campo queda fijo con esa explicación

  const SelectorCaseta({
    super.key,
    required this.etiqueta,
    required this.opciones,
    required this.valor,
    required this.onCambio,
    required this.textoOtro,
    this.ayudaOtro = 'Se escribe solo en este registro',
    this.obligatorio = false,
    this.errorTexto,
    this.primeroEmpresaId,
    this.icono = Icons.arrow_drop_down,
    this.bloqueadoPor,
  });

  @override
  Widget build(BuildContext context) {
    if (bloqueadoPor != null) {
      return InputDecorator(
        decoration: InputDecoration(
          labelText: '$etiqueta${obligatorio ? ' *' : ''}',
          helperText: bloqueadoPor,
          suffixIcon: const Icon(Icons.lock_outline),
          enabled: false,
        ),
        isEmpty: valor == null,
        child: valor == null ? null : Text(valor!.nombre),
      );
    }
    return InkWell(
      onTap: () async {
        final elegido = await showModalBottomSheet<ItemCatalogo>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _Lista(
            titulo: etiqueta,
            opciones: opciones,
            textoOtro: textoOtro,
            ayudaOtro: ayudaOtro,
            primeroEmpresaId: primeroEmpresaId,
          ),
        );
        if (elegido != null) onCambio(elegido);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: '$etiqueta${obligatorio ? ' *' : ''}',
          errorText: errorTexto,
          helperText: esEscritoAMano(valor) ? 'Escrito a mano (no está en la lista)' : null,
          suffixIcon: valor == null
              ? Icon(icono)
              : IconButton(icon: const Icon(Icons.clear), onPressed: () => onCambio(null)),
        ),
        isEmpty: valor == null,
        child: valor == null ? null : Text(valor!.nombre),
      ),
    );
  }
}

class _Lista extends StatefulWidget {
  final String titulo;
  final List<OpcionCaseta> opciones;
  final String textoOtro;
  final String ayudaOtro;
  final String? primeroEmpresaId;
  const _Lista({
    required this.titulo,
    required this.opciones,
    required this.textoOtro,
    required this.ayudaOtro,
    this.primeroEmpresaId,
  });

  @override
  State<_Lista> createState() => _ListaState();
}

class _ListaState extends State<_Lista> {
  final _busqueda = TextEditingController();

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  Future<void> _escribir() async {
    final texto = _busqueda.text.trim();
    if (texto.isNotEmpty) {
      Navigator.pop(context, ItemCatalogo('', texto.toUpperCase()));
      return;
    }
    final c = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(widget.textoOtro),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: widget.titulo, helperText: widget.ayudaOtro),
          onSubmitted: (v) => Navigator.pop(d, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Usar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (!mounted || r == null || r.trim().isEmpty) return;
    Navigator.pop(context, ItemCatalogo('', r.trim().toUpperCase()));
  }

  @override
  Widget build(BuildContext context) {
    final q = _busqueda.text.trim().toLowerCase();
    var lista = widget.opciones;
    if (widget.primeroEmpresaId != null) {
      lista = [
        ...lista.where((o) => o.empresaId == widget.primeroEmpresaId),
        ...lista.where((o) => o.empresaId != widget.primeroEmpresaId),
      ];
    }
    final filtrada = lista
        .where((o) => o.nombre.toLowerCase().contains(q) || (o.detalle ?? '').toLowerCase().contains(q))
        .toList();
    final exacto = lista.any((o) => o.nombre.toLowerCase() == q);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _busqueda,
              autofocus: widget.opciones.length > 6,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: 'Buscar ${widget.titulo.toLowerCase()}', prefixIcon: const Icon(Icons.search)),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final (i, o) in filtrada.indexed) ...[
                if (o.seccion != null && (i == 0 || filtrada[i - 1].seccion != o.seccion))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(o.seccion!,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
                  ),
                ListTile(
                  title: Text(o.nombre),
                  subtitle: o.detalle == null ? null : Text(o.detalle!),
                  onTap: () => Navigator.pop(context, o.item),
                ),
              ],
              if (filtrada.isEmpty && q.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No hay registrados. Usa la opción de escribir.', textAlign: TextAlign.center),
                ),
              const Divider(),
              if (!exacto && filtrada.any((o) => o.seccion != null))
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text('Otros'),
                ),
              if (!exacto)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(q.isEmpty ? widget.textoOtro : 'OTRO: usar «${_busqueda.text.trim().toUpperCase()}»'),
                  subtitle: Text(widget.ayudaOtro),
                  onTap: _escribir,
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}
