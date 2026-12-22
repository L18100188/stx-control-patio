import 'package:flutter/material.dart';

import 'comun.dart';
import 'datos_taller.dart';

/// Ajustes de taller (solo administrador).
class AjustesTallerScreen extends StatefulWidget {
  const AjustesTallerScreen({super.key});

  @override
  State<AjustesTallerScreen> createState() => _AjustesTallerScreenState();
}

class _AjustesTallerScreenState extends State<AjustesTallerScreen> {
  late Future<(Fila, List<Fila>)> _datos = _cargar();
  final _form = GlobalKey<FormState>();
  final _c = <String, TextEditingController>{};
  String? _empresa;
  final _totalizador = TextEditingController();
  bool _hayTotalizador = false;
  bool _cargado = false;
  bool _enviando = false;

  static const _campos = [
    ('monto_autorizacion', 'Monto que requiere autorización de la directora (MXN)',
        'Arriba de este costo estimado, la OT la autoriza dirección.'),
    ('dias_aviso_gerencia', 'Días de OT abierta para avisar a dirección y taller', null),
    ('dias_aviso_documentos', 'Días de anticipación para documentos y licencias por vencer', null),
    ('rendimiento_minimo', 'Rendimiento mínimo aceptable de diésel (km/L)', 'Abajo de esto, la carga se marca para revisar.'),
    ('rendimiento_maximo', 'Rendimiento máximo creíble de diésel (km/L)', 'Arriba de esto, quizá no se llenó el tanque o el km está mal.'),
    ('diesel_tolerancia_galones', 'Diferencia aceptada entre la pantalla y el totalizador (galones)', null),
    ('diesel_folio_inicial', 'Primer folio de las notas de diésel', 'Las de papel llegaron a D-6034.'),
    ('diesel_dias_imagenes', 'Días que se guardan las fotos y la firma de diésel', 'Después se borran para ahorrar espacio.'),
    ('folio_ot_inicial', 'Primer folio de órdenes de trabajo', 'OT-000001 si es 1.'),
  ];

  Future<(Fila, List<Fila>)> _cargar() async => (await DatosTaller.ajustes(), await DatosTaller.empresas());

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    _totalizador.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final p = <String, dynamic>{
      for (final (k, _, _) in _campos) k: num.parse(_c[k]!.text.replaceAll(',', '').trim()),
      'empresa_propia_id': _empresa,
      if (!_hayTotalizador && _totalizador.text.trim().isNotEmpty)
        'diesel_totalizador_inicial': num.parse(_totalizador.text.replaceAll(',', '').trim()),
    };
    final ok = await intentar(context, () => DatosTaller.guardarAjustes(p), exito: 'Ajustes guardados');
    if (!mounted) return;
    setState(() => _enviando = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes de taller')),
      body: FutureBuilder<(Fila, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) {
            return EstadoCarga(snap: snap, reintentar: () => setState(() { _datos = _cargar(); }));
          }
          final (ajustes, empresas) = snap.data!;
          if (!_cargado) {
            _cargado = true;
            for (final (k, _, _) in _campos) {
              _c[k] = TextEditingController(text: '${ajustes[k] ?? ''}');
            }
            _empresa = ajustes['empresa_propia_id'] as String?;
            _hayTotalizador = ajustes['diesel_totalizador_inicial'] != null;
            _totalizador.text = '${ajustes['diesel_totalizador_inicial'] ?? ''}';
          }
          return Form(
            key: _form,
            child: Angosto(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  for (final (k, etiqueta, ayuda) in _campos)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: TextFormField(
                        controller: _c[k],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(labelText: etiqueta, helperText: ayuda, helperMaxLines: 2),
                        validator: (v) {
                          final n = num.tryParse((v ?? '').replaceAll(',', '').trim());
                          return n == null || n <= 0 ? 'Debe ser un número mayor a cero' : null;
                        },
                      ),
                    ),
                  DropdownButtonFormField<String?>(
                    initialValue: empresas.any((e) => e['id'] == _empresa) ? _empresa : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Línea de STX en caseta',
                      helperText: 'Las unidades y operadores que se den de alta quedan en esta línea.',
                      helperMaxLines: 2,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('Sin seleccionar')),
                      for (final e in empresas)
                        DropdownMenuItem<String?>(value: e['id'] as String, child: Text('${e['nombre']}')),
                    ],
                    onChanged: (v) => setState(() => _empresa = v),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _totalizador,
                    enabled: !_hayTotalizador,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Totalizador de la bomba antes de la primera carga (galones)',
                      helperText: _hayTotalizador
                          ? 'Ya capturado. Después sigue solo de una carga a la siguiente.'
                          : 'El contador de abajo de la Fill-Rite, que nunca se reinicia. Se captura una sola vez.',
                      helperMaxLines: 2,
                    ),
                    validator: (v) {
                      if (_hayTotalizador || (v ?? '').trim().isEmpty) return null;
                      final n = num.tryParse(v!.replaceAll(',', '').trim());
                      return n == null || n < 0 ? 'Debe ser un número' : null;
                    },
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _enviando ? null : _guardar,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Guardar'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
