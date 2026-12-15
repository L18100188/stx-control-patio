import 'package:flutter/material.dart';

import '../data/repositorio.dart';

/// Campo que abre una lista con búsqueda del catálogo y permite
/// agregar un elemento nuevo si no existe.
class SelectorCatalogo extends StatelessWidget {
  final Catalogo catalogo;
  final ItemCatalogo? valor;
  final ValueChanged<ItemCatalogo?> onCambio;
  final bool obligatorio;
  final String? empresaId; // filtra operadores por empresa
  final String? errorTexto;
  final String? etiqueta; // texto del campo, si no se quiere el del catálogo

  const SelectorCatalogo({
    super.key,
    required this.catalogo,
    required this.valor,
    required this.onCambio,
    this.obligatorio = false,
    this.empresaId,
    this.errorTexto,
    this.etiqueta,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () async {
        final elegido = await showModalBottomSheet<ItemCatalogo>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (_) => _ListaCatalogo(catalogo: catalogo, empresaId: empresaId),
        );
        if (elegido != null) onCambio(elegido);
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: '${etiqueta ?? catalogo.etiqueta}${obligatorio ? ' *' : ''}',
          errorText: errorTexto,
          suffixIcon: valor == null
              ? const Icon(Icons.arrow_drop_down)
              : IconButton(icon: const Icon(Icons.clear), onPressed: () => onCambio(null)),
        ),
        isEmpty: valor == null,
        child: valor == null ? null : Text(valor!.nombre),
      ),
    );
  }
}

class _ListaCatalogo extends StatefulWidget {
  final Catalogo catalogo;
  final String? empresaId;

  const _ListaCatalogo({required this.catalogo, this.empresaId});

  @override
  State<_ListaCatalogo> createState() => _ListaCatalogoState();
}

class _ListaCatalogoState extends State<_ListaCatalogo> {
  final _repo = Repositorio();
  final _busqueda = TextEditingController();
  late final Future<List<ItemCatalogo>> _items = _repo.catalogo(widget.catalogo);
  bool _agregando = false;

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  Future<void> _agregar(String nombre) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Agregar ${widget.catalogo.etiqueta.toLowerCase()}'),
        content: Text('¿Dar de alta "$nombre"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Agregar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _agregando = true);
    try {
      final nuevo = await _repo.agregarACatalogo(widget.catalogo, nombre, empresaId: widget.empresaId);
      if (mounted) Navigator.pop(context, nuevo);
    } catch (e) {
      if (!mounted) return;
      setState(() => _agregando = false);
      final msg = mensajeDeError(e);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg.contains('duplicate') ? '"$nombre" ya existe en la lista' : msg),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _busqueda,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'Buscar ${widget.catalogo.etiqueta.toLowerCase()}',
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<ItemCatalogo>>(
                future: _items,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done || _agregando) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snap.hasError) {
                    return Center(child: Text(mensajeDeError(snap.error!)));
                  }
                  final texto = _busqueda.text.trim();
                  final q = texto.toLowerCase();
                  var lista = snap.data!;
                  // Operadores de la empresa elegida primero
                  if (widget.empresaId != null) {
                    lista = [
                      ...lista.where((i) => i.empresaId == widget.empresaId),
                      ...lista.where((i) => i.empresaId != widget.empresaId),
                    ];
                  }
                  final filtrada = lista.where((i) => i.nombre.toLowerCase().contains(q)).toList();
                  final existeExacto = lista.any((i) => i.nombre.toLowerCase() == q);
                  return ListView(
                    children: [
                      if (texto.isNotEmpty && !existeExacto)
                        ListTile(
                          leading: const Icon(Icons.add_circle_outline),
                          title: Text('Agregar "$texto"'),
                          onTap: () => _agregar(texto),
                        ),
                      for (final i in filtrada)
                        ListTile(title: Text(i.nombre), onTap: () => Navigator.pop(context, i)),
                      if (filtrada.isEmpty && texto.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('La lista está vacía. Escribe un nombre para agregarlo.',
                              textAlign: TextAlign.center),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
