import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../data/imagenes.dart';
import '../data/repositorio.dart' show mensajeDeError;
import '../widgets/lista_fallas.dart';
import '../widgets/visual.dart';

/// El operador reporta una falla sin cuenta. Se abre con el link (?reportar)
/// o desde el botón del inicio de sesión.
class ReporteFallaScreen extends StatefulWidget {
  /// Pruebas: en lugar de mandar al servidor.
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> p)? enviar;
  const ReporteFallaScreen({super.key, this.enviar});

  @override
  State<ReporteFallaScreen> createState() => _ReporteFallaScreenState();
}

class _ReporteFallaScreenState extends State<ReporteFallaScreen> {
  final _form = GlobalKey<FormState>();
  final _numero = TextEditingController();
  final _nombre = TextEditingController();
  final _telefono = TextEditingController();
  final _fallas = ListaFallasController();
  String _tipo = 'tractocamion';
  bool? _puedeRodar;
  final List<Uint8List> _fotos = [];
  bool _enviando = false;
  bool _intento = false;
  String? _error;
  Map<String, dynamic>? _hecho;

  @override
  void dispose() {
    for (final c in [_numero, _nombre, _telefono]) {
      c.dispose();
    }
    _fallas.dispose();
    super.dispose();
  }

  Future<void> _foto() async {
    final origen = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (_) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.photo_camera),
            title: const Text('Tomar foto'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library),
            title: const Text('Elegir de la galería'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (origen == null) return;
    final x = await ImagePicker().pickImage(source: origen, maxWidth: 1600, maxHeight: 1600, imageQuality: 70);
    if (x == null) return;
    final bytes = optimizarImagen(await x.readAsBytes());
    if (mounted) setState(() => _fotos.add(bytes));
  }

  Future<void> _enviar() async {
    setState(() {
      _error = null;
      _intento = true;
    });
    final ok = _form.currentState!.validate();
    if (!ok || _fallas.vacia || _puedeRodar == null) {
      setState(() => _error = !ok || _fallas.vacia ? 'Revisa los datos marcados' : 'Dinos si la unidad puede rodar');
      return;
    }
    setState(() => _enviando = true);
    try {
      final rutas = <String>[];
      if (widget.enviar == null) {
        final st = Supabase.instance.client.storage.from('taller');
        for (final f in _fotos) {
          final ruta = 'reportes/${const Uuid().v4()}.jpg';
          await st.uploadBinary(ruta, f, fileOptions: const FileOptions(contentType: 'image/jpeg'));
          rutas.add(ruta);
        }
      }
      final p = {
        'tipo': _tipo,
        'numero': _numero.text.trim(),
        'nombre': _nombre.text.trim(),
        'telefono': _telefono.text.trim(),
        'fallas': _fallas.valor,
        'puede_rodar': _puedeRodar,
        'fotos': rutas,
      };
      final r = widget.enviar != null
          ? await widget.enviar!(p)
          : Map<String, dynamic>.from(await Supabase.instance.client.rpc('reportar_falla', params: {'p': p}) as Map);
      if (mounted) setState(() => _hecho = r);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  void _otro() {
    setState(() {
      _hecho = null;
      _numero.clear();
      _fallas.limpiar();
      _intento = false;
      _puedeRodar = null;
      _fotos.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reportar una falla'),
        automaticallyImplyLeading: Navigator.canPop(context),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: _hecho != null ? _gracias(tema) : _formulario(tema),
          ),
        ),
      ),
    );
  }

  Widget _gracias(ThemeData tema) {
    final h = _hecho!;
    return ListView(padding: const EdgeInsets.all(24), children: [
      const SizedBox(height: 24),
      const Icon(Icons.check_circle, size: 72, color: Color(0xFF2E7D32)),
      const SizedBox(height: 16),
      Text('¡Reporte enviado!', textAlign: TextAlign.center, style: tema.textTheme.headlineSmall),
      const SizedBox(height: 8),
      Text(
        h['nueva'] == true
            ? 'Taller ya recibió tu reporte. Folio ${h['folio_texto']}.'
            : 'La unidad ya estaba en taller (${h['folio_texto']}). Tu reporte se agregó a esa orden.',
        textAlign: TextAlign.center,
        style: tema.textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      const Text('Si es urgente, avisa también en despacho.', textAlign: TextAlign.center),
      const SizedBox(height: 32),
      FilledButton.tonalIcon(onPressed: _otro, icon: const Icon(Icons.add), label: const Text('Reportar otra falla')),
    ]);
  }

  Widget _formulario(ThemeData tema) {
    return Form(
      key: _form,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 40), children: [
        const Center(child: LogoStx(alto: 48)),
        const SizedBox(height: 8),
        Text('Para unidades que están en el patio STX. No necesitas cuenta.',
            textAlign: TextAlign.center, style: tema.textTheme.bodySmall),
        const SizedBox(height: 16),
        Text('1. Unidad', style: tema.textTheme.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'tractocamion', label: Text('Tracto'), icon: Icon(Icons.local_shipping)),
            ButtonSegment(value: 'caja', label: Text('Caja'), icon: Icon(Icons.rv_hookup)),
          ],
          selected: {_tipo},
          onSelectionChanged: (s) => setState(() => _tipo = s.first),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _numero,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: _tipo == 'caja' ? 'Número de caja' : 'Número económico del tracto'),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Escribe el número' : null,
        ),
        const SizedBox(height: 20),
        Text('2. ¿Quién reporta?', style: tema.textTheme.titleMedium),
        const SizedBox(height: 8),
        TextFormField(
          controller: _nombre,
          textCapitalization: TextCapitalization.words,
          autofillHints: const [AutofillHints.name],
          decoration: const InputDecoration(labelText: 'Tu nombre', prefixIcon: Icon(Icons.person_outline)),
          validator: (v) => (v ?? '').trim().length < 3 ? 'Escribe tu nombre' : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _telefono,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          decoration: const InputDecoration(labelText: 'Tu teléfono (10 dígitos)', prefixIcon: Icon(Icons.phone_outlined)),
          validator: (v) {
            final d = (v ?? '').replaceAll(RegExp(r'\D'), '');
            return d.length < 10 ? 'Escribe tu teléfono a 10 dígitos' : null;
          },
        ),
        const SizedBox(height: 20),
        Text('3. ¿Qué falla? (puedes poner varias)', style: tema.textTheme.titleMedium),
        const SizedBox(height: 8),
        ListaFallas(controller: _fallas, tipoUnidad: _tipo, mostrarError: _intento),
        const SizedBox(height: 12),
        Text('4. ¿La unidad puede rodar?', style: tema.textTheme.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          emptySelectionAllowed: true,
          segments: const [
            ButtonSegment(value: true, label: Text('Sí puede')),
            ButtonSegment(value: false, label: Text('No puede')),
          ],
          selected: {?_puedeRodar},
          onSelectionChanged: (s) => setState(() => _puedeRodar = s.isEmpty ? null : s.first),
        ),
        const SizedBox(height: 20),
        Text('5. Fotos (opcional)', style: tema.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, f) in _fotos.indexed)
            Stack(children: [
              ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(f, width: 88, height: 88, fit: BoxFit.cover)),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Quitar',
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: () => setState(() => _fotos.removeAt(i)),
                ),
              ),
            ]),
          if (_fotos.length < 3)
            OutlinedButton.icon(onPressed: _foto, icon: const Icon(Icons.add_a_photo_outlined), label: const Text('Agregar foto')),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 16),
          Text(_error!, style: TextStyle(color: tema.colorScheme.error, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _enviando ? null : _enviar,
          icon: _enviando
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send),
          label: const Text('Enviar reporte'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
      ]),
    );
  }
}
