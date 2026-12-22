import 'package:excel/excel.dart' as xls;
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../data/descarga.dart';
import '../data/repositorio.dart' show mensajeDeError;
import '../widgets/firma.dart';
import '../widgets/fotos.dart';
import 'comun.dart';
import 'datos_taller.dart';
import 'ordenes_screen.dart' show fechaHora;

// Fase 2 — Diésel. La bomba Fill-Rite tiene dos contadores: la pantalla de
// arriba (galones de esta carga, se reinicia) y el totalizador de abajo (nunca
// se reinicia). Con los dos se detecta diésel que salió sin registrar.

const _galonALitro = 3.785;

num? _numero(String t) => num.tryParse(t.replaceAll(',', '').trim());

String _dec(num? n, [int d = 1]) {
  if (n == null) return '—';
  final s = n.toStringAsFixed(d);
  final partes = s.split('.');
  final entero = miles(num.parse(partes[0]).abs());
  return '${n < 0 ? '-' : ''}$entero${partes.length > 1 ? '.${partes[1]}' : ''}';
}

String _pesos(num? n) => n == null ? '—' : '\$${_dec(n, 2)}';

Color colorRendimiento(num? r, num minimo, num maximo) {
  if (r == null) return Colors.grey;
  if (r < minimo) return const Color(0xFFC62828);
  if (r > maximo) return const Color(0xFFEF6C00);
  return const Color(0xFF2E7D32);
}

/// Lista con búsqueda para elegir unidad u operador.
Future<Fila?> _elegir(BuildContext context, String titulo, List<Fila> filas, String Function(Fila) texto) {
  return showModalBottomSheet<Fila>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ListaElegir(titulo: titulo, filas: filas, texto: texto),
  );
}

class _ListaElegir extends StatefulWidget {
  final String titulo;
  final List<Fila> filas;
  final String Function(Fila) texto;
  const _ListaElegir({required this.titulo, required this.filas, required this.texto});

  @override
  State<_ListaElegir> createState() => _ListaElegirState();
}

class _ListaElegirState extends State<_ListaElegir> {
  String _buscar = '';

  @override
  Widget build(BuildContext context) {
    final lista = widget.filas.where((f) => widget.texto(f).toLowerCase().contains(_buscar.toLowerCase())).toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(labelText: 'Buscar ${widget.titulo}', prefixIcon: const Icon(Icons.search)),
              onChanged: (v) => setState(() => _buscar = v),
            ),
          ),
          Expanded(
            child: lista.isEmpty
                ? const Center(child: Text('Sin resultados'))
                : ListView.builder(
                    itemCount: lista.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(widget.texto(lista[i])),
                      onTap: () => Navigator.pop(context, lista[i]),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}

// =============================================================================
// Captura de una carga
// =============================================================================
class CargaDieselScreen extends StatefulWidget {
  const CargaDieselScreen({super.key});

  @override
  State<CargaDieselScreen> createState() => _CargaDieselScreenState();
}

class _CargaDieselScreenState extends State<CargaDieselScreen> {
  late Future<(List<Fila>, List<Fila>, Fila)> _datos = _cargar();
  final _form = GlobalKey<FormState>();
  final _km = TextEditingController();
  final _galones = TextEditingController();
  final _totalizador = TextEditingController();
  final _nota = TextEditingController();
  final _fotoBomba = FotosCtrl(maximo: 1);
  final _fotoOdometro = FotosCtrl(maximo: 1);
  final _firma = FirmaCtrl();
  Fila? _unidad;
  Fila? _operador;
  Fila _info = {};
  bool _enviando = false;
  bool _intento = false;

  Future<(List<Fila>, List<Fila>, Fila)> _cargar() async =>
      (await DatosTaller.tractos(), await DatosTaller.operadoresActivos(), await DatosTaller.datosCargaDiesel(null));

  @override
  void initState() {
    super.initState();
    for (final c in [_km, _galones, _totalizador]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_km, _galones, _totalizador, _nota]) {
      c.dispose();
    }
    _fotoBomba.dispose();
    _fotoOdometro.dispose();
    _firma.dispose();
    super.dispose();
  }

  Future<void> _elegirUnidad(List<Fila> tractos) async {
    final u = await _elegir(context, 'unidad', tractos, (f) => 'Unidad ${f['numero']}');
    if (u == null) return;
    setState(() => _unidad = u);
    try {
      final info = await DatosTaller.datosCargaDiesel(u['id'] as String);
      if (mounted && _unidad?['id'] == u['id']) setState(() => _info = info);
    } catch (e) {
      if (mounted) avisar(context, mensajeDeError(e));
    }
  }

  Future<void> _guardar() async {
    setState(() => _intento = true);
    final valido = _form.currentState!.validate();
    if (!valido || _unidad == null || _fotoBomba.vacia || _fotoOdometro.vacia || _firma.vacia) {
      avisar(context, 'Faltan datos, fotos o la firma');
      return;
    }
    setState(() => _enviando = true);
    try {
      final id = const Uuid().v4();
      final firma = await _firma.aPng();
      final rutas = await DatosTaller.subirImagenesDiesel(id, [
        ('bomba', _fotoBomba.fotos.first, tipoFoto(_fotoBomba.fotos.first)),
        ('odometro', _fotoOdometro.fotos.first, tipoFoto(_fotoOdometro.fotos.first)),
        ('firma_operador', firma, 'image/png'),
      ]);
      final r = await DatosTaller.registrarCargaDiesel({
        'unidad_id': _unidad!['id'],
        'operador_id': _operador?['id'],
        'km': _numero(_km.text),
        'galones': _numero(_galones.text),
        'totalizador_final': _numero(_totalizador.text),
        'nota': _nota.text.trim(),
        'imagenes': rutas,
      });
      if (!mounted) return;
      await _mostrarResultado(r);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _enviando = false);
        avisar(context, mensajeDeError(e));
      }
    }
  }

  Future<void> _mostrarResultado(Fila r) {
    final alertas = [for (final a in (r['alertas'] as List? ?? const [])) '$a'];
    return showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        icon: Icon(alertas.isEmpty ? Icons.check_circle : Icons.warning_amber_rounded,
            color: alertas.isEmpty ? Colors.green : Colors.orange, size: 48),
        title: Text('Carga D-${r['folio']} guardada'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_dec(r['litros'] as num?)} litros'),
          if (r['rendimiento'] != null)
            Text('Rendimiento: ${_dec(r['rendimiento'] as num?, 2)} km/L (${_dec(r['km_recorridos'] as num?, 0)} km)')
          else
            const Text('Primer relleno de esta unidad: el rendimiento sale desde la siguiente carga.'),
          for (final a in alertas) ...[
            const SizedBox(height: 8),
            Text('⚠ $a', style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
          ],
          if (alertas.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('Se avisó a taller para revisarla.'),
          ],
        ]),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('Aceptar'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cargar diésel')),
      body: FutureBuilder<(List<Fila>, List<Fila>, Fila)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) {
            return EstadoCarga(snap: snap, reintentar: () => setState(() { _datos = _cargar(); }));
          }
          final (tractos, operadores, general) = snap.data!;
          final info = {...general, ..._info};
          final tIni = info['totalizador_inicial'] as num?;
          if (tIni == null) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Antes de la primera carga, el administrador captura la lectura actual del totalizador de la bomba '
                  '(el contador de abajo) en Admin › Ajustes de taller.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return Form(
            key: _form,
            child: Angosto(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                children: [
                  Text('Nota D-${info['folio']}', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () => _elegirUnidad(tractos),
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Unidad (tractocamión) *',
                        errorText: _intento && _unidad == null ? 'Elige la unidad' : null,
                        suffixIcon: const Icon(Icons.arrow_drop_down),
                      ),
                      isEmpty: _unidad == null,
                      child: _unidad == null ? null : Text('Unidad ${_unidad!['numero']}'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () async {
                      final o = await _elegir(context, 'operador', operadores, (f) => '${f['nombre']}');
                      if (o != null) setState(() => _operador = o);
                    },
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: 'Operador',
                        suffixIcon: _operador == null
                            ? const Icon(Icons.arrow_drop_down)
                            : IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _operador = null)),
                      ),
                      isEmpty: _operador == null,
                      child: _operador == null ? null : Text('${_operador!['nombre']}'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _km,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'Km del odómetro *',
                      helperText: info['km_anterior'] != null
                          ? 'Relleno anterior: ${_dec(info['km_anterior'] as num, 0)} km'
                          : (_unidad == null ? null : 'Primer relleno registrado de esta unidad'),
                    ),
                    validator: (v) {
                      final n = _numero(v ?? '');
                      if (n == null || n <= 0) return 'Captura el kilometraje';
                      final ant = info['km_anterior'] as num?;
                      if (ant != null && n <= ant) return 'Debe ser mayor a ${_dec(ant, 0)}';
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _galones,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Galones de esta carga *',
                      helperText: 'La pantalla de arriba de la bomba (se reinicia en cada carga)',
                    ),
                    validator: (v) => (_numero(v ?? '') ?? 0) <= 0 ? 'Captura los galones' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _totalizador,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Totalizador después de cargar *',
                      helperText: 'El contador de abajo. Antes de esta carga: ${_dec(tIni)} gal',
                    ),
                    validator: (v) {
                      final n = _numero(v ?? '');
                      if (n == null) return 'Captura el totalizador';
                      if (n <= tIni) return 'Debe ser mayor a ${_dec(tIni)}';
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  _Calculo(info: info, km: _numero(_km.text), galones: _numero(_galones.text),
                      totalizador: _numero(_totalizador.text)),
                  const SizedBox(height: 16),
                  CampoFotos(
                    ctrl: _fotoBomba,
                    titulo: 'Foto de la bomba',
                    ayuda: 'Que se vean los dos contadores',
                    obligatoria: true,
                    mostrarError: _intento,
                  ),
                  const SizedBox(height: 12),
                  CampoFotos(
                    ctrl: _fotoOdometro,
                    titulo: 'Foto del odómetro',
                    obligatoria: true,
                    mostrarError: _intento,
                  ),
                  const SizedBox(height: 16),
                  CampoFirma(ctrl: _firma, titulo: 'Firma del operador *', mostrarError: _intento),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nota,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Nota (opcional)'),
                  ),
                  const SizedBox(height: 24),
                  if (_enviando) const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _enviando ? null : _guardar,
                    icon: const Icon(Icons.local_gas_station),
                    label: const Text('Guardar carga'),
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

/// Cálculo en vivo antes de guardar: litros, diésel sin registrar y rendimiento.
class _Calculo extends StatelessWidget {
  final Fila info;
  final num? km;
  final num? galones;
  final num? totalizador;
  const _Calculo({required this.info, this.km, this.galones, this.totalizador});

  @override
  Widget build(BuildContext context) {
    final tIni = info['totalizador_inicial'] as num;
    final kmAnt = info['km_anterior'] as num?;
    final tol = (info['tolerancia_galones'] as num?) ?? 0.5;
    final minimo = (info['rendimiento_minimo'] as num?) ?? 2.8;
    final maximo = (info['rendimiento_maximo'] as num?) ?? 4;
    final litros = galones == null ? null : galones! * _galonALitro;
    final dif = galones == null || totalizador == null ? null : totalizador! - tIni - galones!;
    final recorridos = km == null || kmAnt == null ? null : km! - kmAnt;
    final rend = recorridos == null || litros == null || litros == 0 ? null : recorridos / litros;
    final filas = <(String, String, Color?)>[
      ('Litros', litros == null ? '—' : '${_dec(litros)} L', null),
      if (dif != null)
        (
          'Totalizador contra pantalla',
          dif.abs() <= tol
              ? 'Cuadra'
              : (dif > 0 ? '${_dec(dif)} gal salieron sin registrar' : 'La pantalla marca ${_dec(-dif)} gal de más'),
          dif.abs() <= tol ? const Color(0xFF2E7D32) : const Color(0xFFC62828),
        ),
      if (recorridos != null) ('Km recorridos', '${_dec(recorridos, 0)} km', null),
      if (rend != null)
        ('Rendimiento', '${_dec(rend, 2)} km/L', colorRendimiento(rend, minimo, maximo)),
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Cálculo', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final (e, v, c) in filas)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text(e)),
                Flexible(
                  child: Text(v,
                      textAlign: TextAlign.end,
                      style: TextStyle(color: c, fontWeight: c == null ? null : FontWeight.w700)),
                ),
              ]),
            ),
          Text('Mínimo aceptable ${_dec(minimo, 1)} km/L. El tanque se llena siempre completo.',
              style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

// =============================================================================
// Lista de cargas
// =============================================================================
class CargasDieselScreen extends StatefulWidget {
  final bool administra;
  const CargasDieselScreen({super.key, required this.administra});

  @override
  State<CargasDieselScreen> createState() => _CargasDieselScreenState();
}

class _CargasDieselScreenState extends State<CargasDieselScreen> {
  bool _porRevisar = false;
  late DateTimeRange _rango = _ultimosDias(30);
  late Future<(List<Fila>, Fila)> _datos = _cargar();

  static DateTimeRange _ultimosDias(int n) {
    final hoy = DateUtils.dateOnly(DateTime.now());
    return DateTimeRange(start: hoy.subtract(Duration(days: n - 1)), end: hoy);
  }

  Future<(List<Fila>, Fila)> _cargar() async => (
        await DatosTaller.cargasDiesel(
          desde: _porRevisar ? null : _rango.start,
          hasta: _porRevisar ? null : _rango.end.add(const Duration(days: 1)),
          soloPorRevisar: _porRevisar,
        ),
        await DatosTaller.datosCargaDiesel(null),
      );

  void _recargar() => setState(() { _datos = _cargar(); });

  Future<void> _elegirRango() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: DateTime.now(),
      initialDateRange: _rango,
    );
    if (r != null) {
      _rango = r;
      _recargar();
    }
  }

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Cargas de diesel';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    const columnas = [
      'Folio', 'Fecha', 'Unidad', 'Operador', 'Km', 'Km anterior', 'Km recorridos', 'Galones', 'Litros',
      'Totalizador inicial', 'Totalizador final', 'Diferencia (gal)', 'Rendimiento (km/L)', 'Precio litro', 'Costo',
      'Alertas', 'Revisión', 'Anulada', 'Registró',
    ];
    hoja.appendRow([for (final c in columnas) xls.TextCellValue(c)]);
    xls.CellValue v(Object? x) =>
        x is num ? xls.DoubleCellValue(x.toDouble()) : xls.TextCellValue(x == null ? '' : '$x');
    for (final f in filas) {
      hoja.appendRow([
        v(f['folio_texto']), v(fechaHora(f['creado_en'] as String?)), v(f['unidad_numero']), v(f['operador']),
        v(f['km']), v(f['km_anterior']), v(f['km_recorridos']), v(f['galones']), v(f['litros']),
        v(f['totalizador_inicial']), v(f['totalizador_final']), v(f['diferencia_galones']), v(f['rendimiento']),
        v(f['precio_litro']), v(f['costo']), v((f['alertas'] as List? ?? const []).join('. ')),
        v(f['nota_revision']), v(f['anulada_en'] == null ? '' : 'Sí: ${f['motivo_anulacion']}'), v(f['registrado_por']),
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Diesel_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cargas de diésel'),
        actions: [
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: _recargar),
        ],
      ),
      body: FutureBuilder<(List<Fila>, Fila)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (filas, info) = snap.data!;
          final minimo = (info['rendimiento_minimo'] as num?) ?? 2.8;
          final maximo = (info['rendimiento_maximo'] as num?) ?? 4;
          final validas = filas.where((f) => f['anulada_en'] == null);
          final litros = validas.fold<num>(0, (s, f) => s + ((f['litros'] as num?) ?? 0));
          return Angosto(
            ancho: 900,
            child: RefreshIndicator(
              onRefresh: () async => _recargar(),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
                children: [
                  Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    ChoiceChip(
                      label: const Text('Por periodo'),
                      selected: !_porRevisar,
                      onSelected: (_) {
                        _porRevisar = false;
                        _recargar();
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Por revisar'),
                      avatar: const Icon(Icons.warning_amber_rounded, size: 18),
                      selected: _porRevisar,
                      onSelected: (_) {
                        _porRevisar = true;
                        _recargar();
                      },
                    ),
                    if (!_porRevisar)
                      OutlinedButton.icon(
                        onPressed: _elegirRango,
                        icon: const Icon(Icons.date_range),
                        label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                      ),
                    if (puedeDescargar && filas.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: () => _excel(filas),
                        icon: const Icon(Icons.download),
                        label: const Text('Excel'),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  Text('${validas.length} cargas · ${_dec(litros, 0)} litros',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  if (filas.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(_porRevisar ? 'No hay cargas por revisar' : 'Sin cargas en el periodo',
                          textAlign: TextAlign.center),
                    ),
                  for (final f in filas)
                    _TarjetaCarga(
                      f: f,
                      minimo: minimo,
                      maximo: maximo,
                      onTap: () async {
                        final cambio = await showModalBottomSheet<bool>(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          builder: (_) => _DetalleCarga(f: f, administra: widget.administra),
                        );
                        if (cambio == true) _recargar();
                      },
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

class _TarjetaCarga extends StatelessWidget {
  final Fila f;
  final num minimo;
  final num maximo;
  final VoidCallback onTap;
  const _TarjetaCarga({required this.f, required this.minimo, required this.maximo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final anulada = f['anulada_en'] != null;
    final rend = f['rendimiento'] as num?;
    final alertas = (f['alertas'] as List? ?? const []);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Opacity(
          opacity: anulada ? 0.5 : 1,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('${f['folio_texto']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Expanded(child: Text('Unidad ${f['unidad_numero']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                if (rend != null)
                  Etiqueta('${_dec(rend, 2)} km/L', colorRendimiento(rend, minimo, maximo), icono: Icons.speed),
              ]),
              const SizedBox(height: 4),
              Text('${fechaHora(f['creado_en'] as String?)} · ${f['operador'] ?? 'Sin operador'}',
                  style: Theme.of(context).textTheme.bodySmall),
              Text('${_dec(f['galones'] as num?)} gal · ${_dec(f['litros'] as num?)} L'
                  '${f['km_recorridos'] == null ? '' : ' · ${_dec(f['km_recorridos'] as num, 0)} km'}'),
              if (anulada || alertas.isNotEmpty) const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                if (anulada) const Etiqueta('Anulada', Colors.grey, icono: Icons.block),
                if (!anulada && f['por_revisar'] == true)
                  const Etiqueta('Por revisar', Color(0xFFC62828), icono: Icons.warning_amber_rounded),
                if (!anulada && alertas.isNotEmpty && f['por_revisar'] != true)
                  const Etiqueta('Revisada', Color(0xFF2E7D32), icono: Icons.check),
                for (final a in alertas) Etiqueta('$a', const Color(0xFFEF6C00)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _DetalleCarga extends StatelessWidget {
  final Fila f;
  final bool administra;
  const _DetalleCarga({required this.f, required this.administra});

  Future<void> _revisar(BuildContext context) async {
    final nota = await pedirMotivo(context, 'Marcar como revisada', ayuda: 'Qué se revisó o qué pasó');
    if (nota == null || !context.mounted) return;
    if (await intentar(context, () => DatosTaller.revisarCargaDiesel(f['id'] as String, nota), exito: 'Carga revisada') &&
        context.mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _anular(BuildContext context) async {
    final motivo = await pedirMotivo(context, 'Anular ${f['folio_texto']}',
        ayuda: 'Motivo (solo se anula la última carga)');
    if (motivo == null || !context.mounted) return;
    if (await intentar(context, () => DatosTaller.anularCargaDiesel(f['id'] as String, motivo), exito: 'Carga anulada') &&
        context.mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final anulada = f['anulada_en'] != null;
    final imagenes = [for (final r in (f['imagenes'] as List? ?? const [])) '$r'];
    final datos = <(String, String)>[
      ('Fecha', fechaHora(f['creado_en'] as String?)),
      ('Unidad', '${f['unidad_numero']}'),
      ('Operador', '${f['operador'] ?? '—'}'),
      ('Km', '${_dec(f['km'] as num?, 0)} (anterior ${_dec(f['km_anterior'] as num?, 0)})'),
      ('Km recorridos', _dec(f['km_recorridos'] as num?, 0)),
      ('Galones (pantalla)', _dec(f['galones'] as num?)),
      ('Litros', _dec(f['litros'] as num?)),
      ('Totalizador', '${_dec(f['totalizador_inicial'] as num?)} → ${_dec(f['totalizador_final'] as num?)}'),
      ('Diferencia', '${_dec(f['diferencia_galones'] as num?)} gal'),
      ('Rendimiento', f['rendimiento'] == null ? '— (primer relleno)' : '${_dec(f['rendimiento'] as num, 2)} km/L'),
      ('Costo', f['costo'] == null ? '— (sin precio de pipa)' : _pesos(f['costo'] as num)),
      ('Registró', '${f['registrado_por'] ?? '—'}'),
      if (f['nota'] != null) ('Nota', '${f['nota']}'),
      if (f['revisada_en'] != null) ('Revisión', '${f['nota_revision']} (${f['revisada_por']}, ${fechaHora(f['revisada_en'] as String?)})'),
      if (anulada) ('Anulada', '${f['motivo_anulacion']} (${fechaHora(f['anulada_en'] as String?)})'),
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text('Carga ${f['folio_texto']}', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          for (final a in (f['alertas'] as List? ?? const []))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('⚠ $a', style: const TextStyle(color: Color(0xFFC62828), fontWeight: FontWeight.w600)),
            ),
          for (final (e, v) in datos)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 140, child: Text(e, style: Theme.of(context).textTheme.bodySmall)),
                Expanded(child: Text(v)),
              ]),
            ),
          const SizedBox(height: 12),
          if (f['imagenes_borradas_en'] != null)
            const Text('Las fotos y la firma ya se borraron por antigüedad.')
          else if (imagenes.isNotEmpty)
            Wrap(spacing: 8, runSpacing: 8, children: [for (final r in imagenes) _Imagen(ruta: r)]),
          const SizedBox(height: 16),
          if (administra && !anulada) ...[
            if (f['por_revisar'] == true)
              FilledButton.icon(
                onPressed: () => _revisar(context),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Marcar como revisada'),
              ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _anular(context),
              icon: const Icon(Icons.block),
              label: const Text('Anular carga'),
            ),
          ],
        ],
      ),
    );
  }
}

class _Imagen extends StatelessWidget {
  final String ruta;
  const _Imagen({required this.ruta});

  @override
  Widget build(BuildContext context) {
    final nombre = ruta.split('/').last.split('.').first;
    final titulo = switch (nombre) {
      'bomba' => 'Bomba',
      'odometro' => 'Odómetro',
      'firma_operador' => 'Firma',
      _ => nombre,
    };
    return FutureBuilder<String>(
      future: DatosTaller.urlImagen(ruta),
      builder: (context, snap) {
        final url = snap.data;
        return InkWell(
          onTap: url == null
              ? null
              : () => showDialog<void>(
                    context: context,
                    builder: (d) => Dialog(child: InteractiveViewer(child: Image.network(url))),
                  ),
          child: Column(children: [
            Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade400), borderRadius: BorderRadius.circular(8)),
              clipBehavior: Clip.antiAlias,
              child: url == null
                  ? Center(child: snap.hasError ? const Icon(Icons.broken_image) : const CircularProgressIndicator())
                  : Image.network(url, fit: BoxFit.cover, errorBuilder: (_, _, _) => const Icon(Icons.broken_image)),
            ),
            Text(titulo, style: Theme.of(context).textTheme.bodySmall),
          ]),
        );
      },
    );
  }
}

// =============================================================================
// Rendimiento por unidad
// =============================================================================
class RendimientoDieselScreen extends StatefulWidget {
  const RendimientoDieselScreen({super.key});

  @override
  State<RendimientoDieselScreen> createState() => _RendimientoDieselScreenState();
}

class _RendimientoDieselScreenState extends State<RendimientoDieselScreen> {
  late DateTimeRange _rango = _CargasDieselScreenState._ultimosDias(30);
  late Future<(List<Fila>, Fila)> _datos = _cargar();

  Future<(List<Fila>, Fila)> _cargar() async =>
      (await DatosTaller.reporteDiesel(_rango.start, _rango.end), await DatosTaller.datosCargaDiesel(null));

  void _recargar() => setState(() { _datos = _cargar(); });

  void _excel(List<Fila> filas) {
    final libro = xls.Excel.createExcel();
    const nombre = 'Rendimiento';
    final hoja = libro[nombre];
    libro.setDefaultSheet(nombre);
    for (final n in libro.tables.keys.toList()) {
      if (n != nombre) libro.delete(n);
    }
    const columnas = ['Unidad', 'Cargas', 'Litros', 'Km', 'Rendimiento (km/L)', 'Costo', 'Cargas con alerta', 'Última carga'];
    hoja.appendRow([for (final c in columnas) xls.TextCellValue(c)]);
    xls.CellValue v(Object? x) =>
        x is num ? xls.DoubleCellValue(x.toDouble()) : xls.TextCellValue(x == null ? '' : '$x');
    for (final f in filas) {
      hoja.appendRow([
        v(f['unidad_numero']), v(f['cargas']), v(f['litros']), v(f['km']), v(f['rendimiento']), v(f['costo']),
        v(f['alertas']), v(fechaHora(f['ultima_carga'] as String?)),
      ]);
    }
    final bytes = libro.encode();
    if (bytes != null) {
      descargarArchivo('STX_Rendimiento_${fechaIso(_rango.start)}_${fechaIso(_rango.end)}.xlsx', bytes,
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rendimiento por unidad')),
      body: FutureBuilder<(List<Fila>, Fila)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (filas, info) = snap.data!;
          final minimo = (info['rendimiento_minimo'] as num?) ?? 2.8;
          final maximo = (info['rendimiento_maximo'] as num?) ?? 4;
          final litros = filas.fold<num>(0, (s, f) => s + ((f['litros'] as num?) ?? 0));
          final costo = filas.fold<num>(0, (s, f) => s + ((f['costo'] as num?) ?? 0));
          return Angosto(
            ancho: 900,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
              children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final r = await showDateRangePicker(
                          context: context, firstDate: DateTime(2026), lastDate: DateTime.now(), initialDateRange: _rango);
                      if (r != null) {
                        _rango = r;
                        _recargar();
                      }
                    },
                    icon: const Icon(Icons.date_range),
                    label: Text('${fechaCorta(fechaIso(_rango.start))} – ${fechaCorta(fechaIso(_rango.end))}'),
                  ),
                  if (puedeDescargar && filas.isNotEmpty)
                    OutlinedButton.icon(
                        onPressed: () => _excel(filas), icon: const Icon(Icons.download), label: const Text('Excel')),
                ]),
                const SizedBox(height: 8),
                Text('${filas.length} unidades · ${_dec(litros, 0)} L${costo > 0 ? ' · ${_pesos(costo)}' : ''}. '
                    'Las de peor rendimiento van primero. Rango aceptable: ${_dec(minimo)}–${_dec(maximo)} km/L.',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                if (filas.isEmpty)
                  const Padding(padding: EdgeInsets.all(32), child: Text('Sin cargas en el periodo', textAlign: TextAlign.center)),
                for (final f in filas)
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: colorRendimiento(f['rendimiento'] as num?, minimo, maximo).withValues(alpha: 0.15),
                        child: Icon(Icons.local_shipping,
                            color: colorRendimiento(f['rendimiento'] as num?, minimo, maximo)),
                      ),
                      title: Text('Unidad ${f['unidad_numero']}'),
                      subtitle: Text('${f['cargas']} cargas · ${_dec(f['litros'] as num?, 0)} L'
                          '${f['km'] == null ? '' : ' · ${_dec(f['km'] as num, 0)} km'}'
                          '${(f['alertas'] as num? ?? 0) > 0 ? ' · ${f['alertas']} con alerta' : ''}'),
                      trailing: Text(
                        f['rendimiento'] == null ? '—' : '${_dec(f['rendimiento'] as num, 2)}\nkm/L',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colorRendimiento(f['rendimiento'] as num?, minimo, maximo),
                        ),
                      ),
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

// =============================================================================
// Tanque y pipas
// =============================================================================
class TanqueDieselScreen extends StatefulWidget {
  const TanqueDieselScreen({super.key});

  @override
  State<TanqueDieselScreen> createState() => _TanqueDieselScreenState();
}

class _TanqueDieselScreenState extends State<TanqueDieselScreen> {
  late Future<(Fila, List<Fila>)> _datos = _cargar();

  Future<(Fila, List<Fila>)> _cargar() async => (await DatosTaller.resumenTanque(), await DatosTaller.pipas());

  void _recargar() => setState(() { _datos = _cargar(); });

  Future<void> _nuevaPipa() async {
    final ok = await showDialog<bool>(context: context, builder: (_) => const _DialogoPipa());
    if (ok == true) _recargar();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tanque y pipas')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _nuevaPipa,
        icon: const Icon(Icons.add),
        label: const Text('Registrar pipa'),
      ),
      body: FutureBuilder<(Fila, List<Fila>)>(
        future: _datos,
        builder: (context, snap) {
          if (!snap.hasData) return EstadoCarga(snap: snap, reintentar: _recargar);
          final (t, pipas) = snap.data!;
          final entrados = (t['litros_entrados'] as num?) ?? 0;
          final cargados = (t['litros_cargados'] as num?) ?? 0;
          return Angosto(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Tanque', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 8),
                      _filaDato('Entró en pipas', '${_dec(entrados, 0)} L'),
                      _filaDato('Salió en cargas registradas', '${_dec(cargados, 0)} L'),
                      _filaDato('Debería quedar', '${_dec(entrados - cargados, 0)} L', negrita: true),
                      _filaDato('Último totalizador', '${_dec(t['ultimo_totalizador'] as num?)} gal'),
                      _filaDato('Precio por litro (última pipa)', _pesos(t['precio_litro'] as num?)),
                      if ((t['por_revisar'] as num? ?? 0) > 0)
                        _filaDato('Cargas por revisar', '${t['por_revisar']}', color: const Color(0xFFC62828)),
                      const SizedBox(height: 8),
                      Text(
                        'Compara "Debería quedar" con la regla del tanque. Si queda menos, salió diésel que no se registró.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 8),
                Text('Pipas', style: Theme.of(context).textTheme.titleMedium),
                if (pipas.isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: Text('Sin pipas registradas', textAlign: TextAlign.center)),
                for (final p in pipas)
                  Opacity(
                    opacity: p['anulada_en'] == null ? 1 : 0.5,
                    child: Card(
                      child: ListTile(
                        leading: const Icon(Icons.local_shipping_outlined),
                        title: Text('${_dec(p['litros'] as num?, 0)} L · ${fechaCorta(p['fecha'] as String?)}'),
                        subtitle: Text([
                          if (p['proveedor'] != null) '${p['proveedor']}',
                          if (p['precio_litro'] != null) '${_pesos(p['precio_litro'] as num)}/L',
                          if (p['importe'] != null) 'Total ${_pesos(p['importe'] as num)}',
                          if (p['factura'] != null) 'Factura ${p['factura']}',
                          if (p['anulada_en'] != null) 'ANULADA',
                        ].join(' · ')),
                        trailing: p['anulada_en'] != null
                            ? null
                            : IconButton(
                                tooltip: 'Anular',
                                icon: const Icon(Icons.block),
                                onPressed: () async {
                                  final si = await showDialog<bool>(
                                    context: context,
                                    builder: (d) => AlertDialog(
                                      title: const Text('¿Anular esta pipa?'),
                                      actions: [
                                        TextButton(onPressed: () => Navigator.pop(d), child: const Text('No')),
                                        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Anular')),
                                      ],
                                    ),
                                  );
                                  if (si == true && context.mounted &&
                                      await intentar(context, () => DatosTaller.anularPipa(p['id'] as String))) {
                                    _recargar();
                                  }
                                },
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _filaDato(String e, String v, {bool negrita = false, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(e)),
          Text(v, style: TextStyle(fontWeight: negrita || color != null ? FontWeight.w700 : null, color: color)),
        ]),
      );
}

class _DialogoPipa extends StatefulWidget {
  const _DialogoPipa();

  @override
  State<_DialogoPipa> createState() => _DialogoPipaState();
}

class _DialogoPipaState extends State<_DialogoPipa> {
  final _form = GlobalKey<FormState>();
  final _litros = TextEditingController();
  final _precio = TextEditingController();
  final _factura = TextEditingController();
  final _nota = TextEditingController();
  String _fecha = fechaIso(DateTime.now());
  String? _proveedor;
  late final Future<List<Fila>> _proveedores = DatosTaller.proveedores();
  bool _enviando = false;

  @override
  void dispose() {
    for (final c in [_litros, _precio, _factura, _nota]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _guardar() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _enviando = true);
    final ok = await intentar(
      context,
      () => DatosTaller.registrarPipa({
        'fecha': _fecha,
        'litros': _numero(_litros.text),
        'precio_litro': _numero(_precio.text),
        'proveedor_id': _proveedor,
        'factura': _factura.text.trim(),
        'nota': _nota.text.trim(),
      }),
      exito: 'Pipa registrada',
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
      title: const Text('Registrar pipa'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CampoFecha(etiqueta: 'Fecha', valor: _fecha, alCambiar: (v) => setState(() => _fecha = v ?? _fecha)),
            TextFormField(
              controller: _litros,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Litros que entraron *'),
              validator: (v) => (_numero(v ?? '') ?? 0) <= 0 ? 'Captura los litros' : null,
            ),
            TextFormField(
              controller: _precio,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Precio por litro', helperText: 'Para calcular el costo de cada carga'),
              validator: (v) => (v ?? '').trim().isEmpty || (_numero(v!) ?? 0) > 0 ? null : 'Número mayor a cero',
            ),
            FutureBuilder<List<Fila>>(
              future: _proveedores,
              builder: (context, snap) => DropdownButtonFormField<String?>(
                initialValue: _proveedor,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Proveedor'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Sin proveedor')),
                  for (final p in snap.data ?? const <Fila>[])
                    if (p['activo'] != false)
                      DropdownMenuItem<String?>(value: p['id'] as String, child: Text('${p['nombre']}')),
                ],
                onChanged: (v) => setState(() => _proveedor = v),
              ),
            ),
            TextFormField(controller: _factura, decoration: const InputDecoration(labelText: 'Factura')),
            TextFormField(controller: _nota, decoration: const InputDecoration(labelText: 'Nota')),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _enviando ? null : _guardar, child: const Text('Guardar')),
      ],
    );
  }
}
