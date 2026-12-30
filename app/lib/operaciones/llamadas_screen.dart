import 'package:flutter/material.dart';

import '../taller/comun.dart';
import '../taller/datos_taller.dart' show Fila;
import '../util.dart';
import 'datos_ops.dart';

/// Bitácora de llamadas del cliente: lo que pidió o reclamó, ligado al servicio.
class LlamadasScreen extends StatefulWidget {
  final FuenteOps fuente;
  const LlamadasScreen({super.key, this.fuente = const FuenteOps()});

  @override
  State<LlamadasScreen> createState() => _LlamadasScreenState();
}

class _LlamadasScreenState extends State<LlamadasScreen> {
  late Future<List<Fila>> _datos = _cargar();
  bool _soloAbiertas = false;
  String _q = '';

  Future<List<Fila>> _cargar() {
    final h = DateTime.now();
    return widget.fuente.llamadas(h.subtract(const Duration(days: 30)), h);
  }

  void _recargar() {
    setState(() {
      _datos = _cargar();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Llamadas de clientes'),
        actions: [IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          if (await registrarLlamada(context, widget.fuente) == true) _recargar();
        },
        icon: const Icon(Icons.add_call),
        label: const Text('Llamada'),
      ),
      body: FutureBuilder<List<Fila>>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final q = _q.trim().toUpperCase();
          final lista = [
            for (final l in snap.data!)
              if ((!_soloAbiertas || l['resuelta'] != true) && (q.isEmpty || '${l['cliente']} ${l['nota']}'.toUpperCase().contains(q))) l
          ];
          return Angosto(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar cliente o texto'),
                onChanged: (v) => setState(() => _q = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Solo abiertas (${snap.data!.where((l) => l['resuelta'] != true).length})'),
                value: _soloAbiertas,
                onChanged: (v) => setState(() => _soloAbiertas = v),
              ),
              if (lista.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Sin llamadas'))),
              for (final l in lista) TarjetaLlamada(fuente: widget.fuente, l: l, alCambiar: _recargar, conCliente: true),
            ]),
          );
        },
      ),
    );
  }
}

class TarjetaLlamada extends StatelessWidget {
  final FuenteOps fuente;
  final Fila l;
  final VoidCallback alCambiar;
  final bool conCliente;
  const TarjetaLlamada({super.key, required this.fuente, required this.l, required this.alCambiar, this.conCliente = false});

  @override
  Widget build(BuildContext context) {
    final resuelta = l['resuelta'] == true;
    final reclamo = l['tipo'] == 'reclamo';
    final d = DateTime.tryParse(texto(l['en']));
    return Card(
      child: ListTile(
        leading: Icon(reclamo ? Icons.report_outlined : Icons.call_outlined,
            color: resuelta ? Colors.grey : (reclamo ? const Color(0xFFC62828) : null)),
        title: Text([if (conCliente) texto(l['cliente']), tiposLlamada[l['tipo']] ?? texto(l['tipo']), if (l['folio'] != null) '${l['folio']}']
            .join(' · ')),
        subtitle: Text('${l['nota']}\n${d == null ? '' : fechaHora(d.toLocal())}${l['por_nombre'] != null ? ' · ${l['por_nombre']}' : ''}'),
        isThreeLine: true,
        trailing: Checkbox(
          value: resuelta,
          semanticLabel: 'Resuelta',
          onChanged: (v) async {
            if (await intentar(context, () => fuente.resolverLlamada('${l['id']}', v ?? false))) alCambiar();
          },
        ),
      ),
    );
  }
}

/// Registra una llamada del cliente (pedido, reclamo, consulta…).
Future<bool?> registrarLlamada(BuildContext context, FuenteOps fuente,
    {String? clienteId, String? cliente, String? movId, String? folio}) async {
  List<Fila> clientes = const [];
  if (clienteId == null && cliente == null) {
    try {
      clientes = await fuente.clientes();
    } catch (_) {}
  }
  if (!context.mounted) return null;
  final nota = TextEditingController();
  var tipo = 'consulta';
  String? cli = clienteId;
  String? nombre = cliente;
  return showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text('Llamada${folio != null ? ' · $folio' : ''}'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (clienteId == null && cliente == null)
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: cli,
                decoration: const InputDecoration(labelText: 'Cliente *'),
                items: [for (final x in clientes) DropdownMenuItem(value: '${x['id']}', child: Text('${x['nombre']}'))],
                onChanged: (v) => set(() => cli = v),
              )
            else
              ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.business_outlined), title: Text(nombre ?? '')),
            DropdownButtonFormField<String>(
              initialValue: tipo,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Tipo'),
              items: [for (final e in tiposLlamada.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => set(() => tipo = v ?? tipo),
            ),
            TextField(
              controller: nota,
              maxLines: 3,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Qué pidió o reclamó *'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () async {
              final ok = await intentar(
                c,
                () => fuente.guardarLlamada({'cliente_id': cli, 'cliente': nombre, 'mov_id': movId, 'tipo': tipo, 'nota': nota.text}),
                exito: 'Llamada registrada',
              );
              if (ok && c.mounted) Navigator.pop(c, true);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}
