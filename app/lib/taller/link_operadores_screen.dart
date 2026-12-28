import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import 'comun.dart';
import 'datos_taller.dart' show Fila;
import 'ordenes_screen.dart' show fechaHora;

/// Link del panel web para que los operadores reporten fallas sin cuenta.
String? linkReportes() {
  final base = kIsWeb ? Uri.base.origin : Config.panelUrl.replaceAll(RegExp(r'/+$'), '');
  return base.isEmpty ? null : '$base/?reportar';
}

/// Taller: link y QR para operadores, encender/apagar y últimos reportes.
class LinkOperadoresScreen extends StatefulWidget {
  final Future<Fila> Function()? cargar; // pruebas
  const LinkOperadoresScreen({super.key, this.cargar});

  @override
  State<LinkOperadoresScreen> createState() => _LinkOperadoresScreenState();
}

class _LinkOperadoresScreenState extends State<LinkOperadoresScreen> {
  late Future<Fila> _datos = _cargar();

  Future<Fila> _cargar() async => widget.cargar != null
      ? widget.cargar!()
      : Map<String, dynamic>.from(await Supabase.instance.client.rpc('reportes_operador_lista') as Map);

  void _recargar() {
    setState(() {
      _datos = _cargar();
    });
  }

  Future<void> _activar(bool v) async {
    final ok = await intentar(
      context,
      () => Supabase.instance.client.rpc('activar_reportes_operador', params: {'p_activo': v}),
      exito: v ? 'Reportes en línea encendidos' : 'Reportes en línea apagados',
    );
    if (ok) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    final link = linkReportes();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Link para operadores'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _recargar, icon: const Icon(Icons.refresh))],
      ),
      body: FutureBuilder<Fila>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final d = snap.data!;
          final activo = d['activo'] == true;
          final reportes = [for (final r in d['reportes'] as List? ?? const []) Map<String, dynamic>.from(r as Map)];
          return Angosto(
            ancho: 860,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Los operadores reportan una falla sin cuenta. Solo para unidades en el patio STX; '
                        'llega como solicitud de OT.', style: tema.textTheme.bodyMedium),
                    const SizedBox(height: 12),
                    if (link == null)
                      const Text('Abre esta pantalla desde el panel web (PC) para ver el link y el QR.')
                    else ...[
                      Center(
                        child: Container(
                          color: Colors.white,
                          padding: const EdgeInsets.all(8),
                          child: QrImageView(data: link, size: 180, backgroundColor: Colors.white),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(link, textAlign: TextAlign.center, style: tema.textTheme.titleSmall),
                      const SizedBox(height: 8),
                      Center(
                        child: FilledButton.tonalIcon(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: link));
                            avisar(context, 'Link copiado');
                          },
                          icon: const Icon(Icons.copy),
                          label: const Text('Copiar link'),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('Imprime el QR para la ventanilla o manda el link por WhatsApp; '
                          'el operador lo guarda en sus marcadores.',
                          textAlign: TextAlign.center, style: tema.textTheme.bodySmall),
                    ],
                    const Divider(height: 24),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: activo,
                      onChanged: _activar,
                      title: const Text('Recibir reportes en línea'),
                      subtitle: Text(activo ? 'Encendido' : 'Apagado: el link dice que avisen en despacho'),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              Text('Últimos reportes', style: tema.textTheme.titleMedium),
              if (reportes.isEmpty)
                const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('Todavía no hay reportes.'))),
              for (final r in reportes)
                Card(
                  child: ListTile(
                    leading: Icon(r['puede_rodar'] == false ? Icons.warning_amber : Icons.build_circle_outlined,
                        color: r['puede_rodar'] == false ? const Color(0xFFC62828) : null),
                    title: Text('${r['unidad_tipo'] == 'caja' ? 'Caja' : 'Tracto'} ${r['unidad']} · ${r['sistema'] ?? 'Falla'}'),
                    subtitle: Text([
                      '${r['falla']}',
                      '${r['nombre']} · ${r['telefono']} · ${r['registrado'] == true ? 'operador registrado' : 'no registrado'}',
                      '${fechaHora(r['creado_en'] as String?)}'
                          '${r['ot'] != null ? ' · ${r['nueva_ot'] == true ? 'Solicitud' : 'Agregado a'} ${r['ot']}' : ''}'
                          '${(r['fotos'] as num? ?? 0) > 0 ? ' · ${r['fotos']} foto(s)' : ''}',
                    ].join('\n')),
                    isThreeLine: true,
                  ),
                ),
            ]),
          );
        },
      ),
    );
  }
}
