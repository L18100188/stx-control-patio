import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositorio.dart';
import '../util.dart';

/// Solo admin: programación del inventario por correo y destinatarios.
class InventarioCorreoScreen extends StatefulWidget {
  const InventarioCorreoScreen({super.key});

  @override
  State<InventarioCorreoScreen> createState() => _InventarioCorreoScreenState();
}

class _InventarioCorreoScreenState extends State<InventarioCorreoScreen> {
  SupabaseClient get _db => Supabase.instance.client;

  bool _cargando = true;
  String? _error;
  bool _activo = false;
  List<String> _horas = [];
  bool _cambios = false;
  bool _guardando = false;
  bool _enviando = false;
  List<Map<String, dynamic>> _destinatarios = [];
  // Recordatorio de pendientes sin decisión
  bool _recActivo = true;
  int _recMinutos = 30;
  int _recRepetir = 60;
  bool _recCambios = false;
  bool _bloqueo = true; // caseta bloqueada mientras una unidad espera autorización
  bool _conteoActivo = true; // recordatorio del conteo diario
  String _conteoHora = '12:00';
  List<Map<String, dynamic>> _envios = [];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final cfg = await _db.from('configuracion').select('valor').eq('clave', 'reporte_inventario').maybeSingle();
      final valor = Map<String, dynamic>.from((cfg?['valor'] as Map?) ?? const {});
      final dest = await _db.from('correo_destinatarios').select().order('email');
      final rec = await _db.from('configuracion').select('valor').eq('clave', 'recordatorio_pendientes').maybeSingle();
      final r = Map<String, dynamic>.from((rec?['valor'] as Map?) ?? const {});
      final blq = await _db.from('configuracion').select('valor').eq('clave', 'bloqueo_pendientes').maybeSingle();
      final cd = await _db.from('configuracion').select('valor').eq('clave', 'conteo_diario').maybeSingle();
      final env = await _db.from('correos_inventario').select().order('creado_en', ascending: false).limit(10);
      setState(() {
        _activo = valor['activo'] == true;
        _horas = ((valor['horas'] as List?) ?? const []).cast<String>()..sort();
        _destinatarios = dest;
        _recActivo = r['activo'] != false;
        _recMinutos = (r['minutos'] as num?)?.toInt() ?? 30;
        _recRepetir = (r['repetir_cada'] as num?)?.toInt() ?? 60;
        _recCambios = false;
        _bloqueo = (blq?['valor'] as Map?)?['activo'] != false;
        _conteoActivo = (cd?['valor'] as Map?)?['activo'] != false;
        _conteoHora = ((cd?['valor'] as Map?)?['hora_limite'] as String?) ?? '12:00';
        _envios = env;
        _cambios = false;
        _cargando = false;
      });
    } catch (e) {
      setState(() {
        _error = mensajeDeError(e);
        _cargando = false;
      });
    }
  }

  void _aviso(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _agregarHora() async {
    final h = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 7, minute: 0),
      helpText: 'Hora de envío (Nuevo Laredo)',
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (h == null) return;
    final texto = '${dosDigitos(h.hour)}:${dosDigitos(h.minute)}';
    if (_horas.contains(texto)) return;
    setState(() {
      _horas = [..._horas, texto]..sort();
      _cambios = true;
    });
  }

  Future<void> _guardar() async {
    setState(() => _guardando = true);
    try {
      await _db.rpc('guardar_programacion_inventario', params: {'p_activo': _activo, 'p_horas': _horas});
      _aviso(_activo
          ? 'Guardado: se enviará ${_horas.length} ${_horas.length == 1 ? 'vez' : 'veces'} al día'
          : 'Guardado: envío automático apagado');
      setState(() => _cambios = false);
    } catch (e) {
      _aviso(mensajeDeError(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _guardarConteo({bool? activo, String? hora}) async {
    final a = activo ?? _conteoActivo, h = hora ?? _conteoHora;
    try {
      await _db.rpc('guardar_conteo_diario', params: {'p_activo': a, 'p_hora': h});
      setState(() {
        _conteoActivo = a;
        _conteoHora = h;
      });
      _aviso('Conteo diario guardado');
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  Future<void> _elegirHoraConteo() async {
    final partes = _conteoHora.split(':');
    final h = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(partes[0]), minute: int.parse(partes[1])),
      helpText: 'Hora límite del conteo (Nuevo Laredo)',
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (h != null) await _guardarConteo(hora: '${dosDigitos(h.hour)}:${dosDigitos(h.minute)}');
  }

  Future<void> _cambiarBloqueo(bool v) async {
    setState(() => _bloqueo = v);
    try {
      await _db.rpc('guardar_bloqueo_pendientes', params: {'p_activo': v});
      _aviso(v ? 'Bloqueo de caseta activado' : 'Bloqueo de caseta apagado');
    } catch (e) {
      setState(() => _bloqueo = !v);
      _aviso(mensajeDeError(e));
    }
  }

  Future<void> _guardarRecordatorio() async {
    try {
      await _db.rpc('guardar_recordatorio',
          params: {'p_activo': _recActivo, 'p_minutos': _recMinutos, 'p_repetir': _recRepetir});
      _aviso('Recordatorio guardado');
      setState(() => _recCambios = false);
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  Future<void> _enviarAhora() async {
    setState(() => _enviando = true);
    try {
      await _db.rpc('solicitar_inventario');
      await _db.functions.invoke('enviar-correo', queryParameters: {'esperar': '1'});
      _aviso('Inventario enviado');
    } catch (e) {
      _aviso('Se pidió el envío; si no llega en unos minutos revisa "Últimos envíos". ${mensajeDeError(e)}');
    } finally {
      if (mounted) {
        setState(() => _enviando = false);
        _cargar();
      }
    }
  }

  Future<void> _agregarCorreo() async {
    final c = TextEditingController();
    final correo = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Agregar destinatario'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Correo', hintText: 'nombre@empresa.com'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text.trim().toLowerCase()), child: const Text('Agregar')),
        ],
      ),
    );
    Future.delayed(const Duration(seconds: 1), c.dispose);
    if (correo == null || correo.isEmpty) return;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(correo)) {
      _aviso('Ese correo no es válido');
      return;
    }
    try {
      await _db.from('correo_destinatarios').insert({'email': correo});
      _cargar();
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  Future<void> _cambiarDestinatario(Map<String, dynamic> d, {bool? activo, bool borrar = false, Map<String, bool>? grupos}) async {
    try {
      if (grupos != null) {
        await _db.from('correo_destinatarios').update(grupos).eq('id', d['id'] as String);
      } else if (borrar) {
        await _db.from('correo_destinatarios').delete().eq('id', d['id'] as String);
      } else {
        await _db.from('correo_destinatarios').update({'activo': activo}).eq('id', d['id'] as String);
      }
      _cargar();
    } catch (e) {
      _aviso(mensajeDeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context);
    Widget titulo(IconData i, String t) => Row(children: [
          Icon(i, color: tema.colorScheme.primary),
          const SizedBox(width: 8),
          Text(t, style: tema.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
        ]);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Correos y avisos'),
        actions: [IconButton(tooltip: 'Actualizar', onPressed: _cargar, icon: const Icon(Icons.refresh))],
      ),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        // ---------------------------------------------------- Programación
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              titulo(Icons.schedule_send, 'Envío automático'),
                              const SizedBox(height: 4),
                              const Text('El inventario completo del patio (con Excel) se envía a los destinatarios '
                                  'a las horas que elijas. Horario de Nuevo Laredo.'),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(_activo ? 'Activado' : 'Apagado',
                                    style: TextStyle(fontWeight: FontWeight.bold, color: _activo ? Colors.green.shade700 : null)),
                                value: _activo,
                                onChanged: (v) => setState(() {
                                  _activo = v;
                                  _cambios = true;
                                }),
                              ),
                              Text(
                                _horas.isEmpty
                                    ? 'Sin horas programadas'
                                    : '${_horas.length} ${_horas.length == 1 ? 'envío' : 'envíos'} al día:',
                                style: tema.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 8),
                              Wrap(spacing: 8, runSpacing: 8, children: [
                                for (final h in _horas)
                                  InputChip(
                                    avatar: const Icon(Icons.access_time, size: 18),
                                    label: Text(h, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                    onDeleted: () => setState(() {
                                      _horas = _horas.where((x) => x != h).toList();
                                      _cambios = true;
                                    }),
                                  ).animate().fadeIn().scale(begin: const Offset(0.8, 0.8)),
                                ActionChip(
                                  avatar: const Icon(Icons.add, size: 18),
                                  label: const Text('Agregar hora'),
                                  onPressed: _agregarHora,
                                ),
                              ]),
                              const SizedBox(height: 16),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton.icon(
                                  onPressed: !_cambios || _guardando ? null : _guardar,
                                  icon: const Icon(Icons.save),
                                  label: Text(_guardando ? 'Guardando…' : 'Guardar programación'),
                                ),
                              ),
                            ]),
                          ),
                        ),

                        // ---------------------------------------------------- Enviar ahora
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.send),
                            title: const Text('Enviar el inventario ahora'),
                            subtitle: const Text('Un envío inmediato, aparte de los programados'),
                            trailing: FilledButton.tonal(
                              onPressed: _enviando ? null : _enviarAhora,
                              child: Text(_enviando ? 'Enviando…' : 'Enviar'),
                            ),
                          ),
                        ),

                        // ---------------------------------------------------- Bloqueo de caseta
                        Card(
                          child: SwitchListTile(
                            secondary: Icon(Icons.lock_clock, color: _bloqueo ? Colors.red : Colors.grey),
                            title: const Text('Bloquear caseta mientras una unidad espera autorización'),
                            subtitle: const Text('El pase rojo no se puede cerrar y no se registran otras entradas ni '
                                'salidas de unidades hasta que se autorice o rechace. Las personas no se bloquean.'),
                            value: _bloqueo,
                            onChanged: _cambiarBloqueo,
                          ),
                        ),

                        // ---------------------------------------------------- Conteo diario
                        Card(
                          child: Column(children: [
                            SwitchListTile(
                              secondary: const Icon(Icons.fact_check_outlined),
                              title: const Text('Conteo de patio obligatorio una vez al día'),
                              subtitle: const Text('El guardia ve un aviso en el menú hasta hacerlo. Si a la hora '
                                  'límite no se ha hecho, se avisa por correo. No bloquea nada.'),
                              value: _conteoActivo,
                              onChanged: (v) => _guardarConteo(activo: v),
                            ),
                            ListTile(
                              enabled: _conteoActivo,
                              leading: const Icon(Icons.access_time),
                              title: const Text('Hora límite'),
                              trailing: Text(_conteoHora, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                              onTap: _elegirHoraConteo,
                            ),
                          ]),
                        ),

                        // ---------------------------------------------------- Recordatorio de pendientes
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              titulo(Icons.alarm, 'Recordatorio de pendientes'),
                              const SizedBox(height: 4),
                              const Text('Si una anomalía, salida retenida o conflicto no se autoriza ni se rechaza, '
                                  'se avisa por correo a los destinatarios.'),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(_recActivo ? 'Activado' : 'Apagado'),
                                value: _recActivo,
                                onChanged: (v) => setState(() {
                                  _recActivo = v;
                                  _recCambios = true;
                                }),
                              ),
                              Row(children: [
                                const Expanded(child: Text('Primer aviso a los')),
                                DropdownButton<int>(
                                  value: _recMinutos,
                                  items: [
                                    for (final m in {15, 30, 45, 60, 90, 120, _recMinutos}.toList()..sort())
                                      DropdownMenuItem(value: m, child: Text('$m min')),
                                  ],
                                  onChanged: (v) => setState(() {
                                    _recMinutos = v!;
                                    _recCambios = true;
                                  }),
                                ),
                              ]),
                              Row(children: [
                                const Expanded(child: Text('Repetir cada')),
                                DropdownButton<int>(
                                  value: _recRepetir,
                                  items: [
                                    for (final m in {30, 60, 120, 240, _recRepetir}.toList()..sort())
                                      DropdownMenuItem(value: m, child: Text(m < 60 ? '$m min' : '${m ~/ 60} h')),
                                  ],
                                  onChanged: (v) => setState(() {
                                    _recRepetir = v!;
                                    _recCambios = true;
                                  }),
                                ),
                              ]),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton.icon(
                                  onPressed: _recCambios ? _guardarRecordatorio : null,
                                  icon: const Icon(Icons.save),
                                  label: const Text('Guardar recordatorio'),
                                ),
                              ),
                            ]),
                          ),
                        ),

                        // ---------------------------------------------------- Destinatarios
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              titulo(Icons.alternate_email, 'Destinatarios'),
                              const SizedBox(height: 4),
                              const Text('Marca qué correos recibe cada uno. Caseta: inventario, entradas, salidas y '
                                  'autorizaciones. Diésel: rellenos con rendimiento bajo o diésel sin registrar.'),
                              const SizedBox(height: 8),
                              for (final d in _destinatarios)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(Icons.mail_outline, color: d['activo'] == true ? null : Colors.grey),
                                  title: Text(d['email'] as String,
                                      style: TextStyle(
                                          decoration: d['activo'] == true ? null : TextDecoration.lineThrough)),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Wrap(spacing: 6, runSpacing: 4, children: [
                                      for (final (clave, texto, icono) in const [
                                        ('caseta', 'Caseta', Icons.security_outlined),
                                        ('diesel', 'Diésel', Icons.local_gas_station_outlined),
                                      ])
                                        FilterChip(
                                          avatar: Icon(icono, size: 16),
                                          label: Text(texto),
                                          visualDensity: VisualDensity.compact,
                                          selected: d[clave] != false && (clave == 'caseta' || d[clave] == true),
                                          onSelected: (v) => _cambiarDestinatario(d, grupos: {clave: v}),
                                        ),
                                    ]),
                                  ),
                                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                    Switch(
                                      value: d['activo'] == true,
                                      onChanged: (v) => _cambiarDestinatario(d, activo: v),
                                    ),
                                    IconButton(
                                      tooltip: 'Quitar',
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () => _cambiarDestinatario(d, borrar: true),
                                    ),
                                  ]),
                                ),
                              TextButton.icon(
                                onPressed: _agregarCorreo,
                                icon: const Icon(Icons.add),
                                label: const Text('Agregar correo'),
                              ),
                            ]),
                          ),
                        ),

                        // ---------------------------------------------------- Últimos envíos
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              titulo(Icons.history, 'Últimos envíos'),
                              const SizedBox(height: 8),
                              if (_envios.isEmpty) const Text('Todavía no hay envíos'),
                              for (final e in _envios)
                                ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Icon(
                                    e['enviado_en'] != null
                                        ? Icons.check_circle
                                        : (e['ultimo_error'] != null ? Icons.error_outline : Icons.schedule),
                                    color: e['enviado_en'] != null
                                        ? Colors.green
                                        : (e['ultimo_error'] != null ? Colors.red : Colors.orange),
                                  ),
                                  title: Text('${fechaHora(DateTime.parse(e['programado_para'] as String))}'
                                      '${e['manual'] == true ? ' · manual' : ''}'),
                                  subtitle: Text(e['enviado_en'] != null
                                      ? 'Enviado ${fechaHora(DateTime.parse(e['enviado_en'] as String))}'
                                      : (e['ultimo_error'] as String? ?? 'Pendiente')),
                                ),
                            ]),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
    );
  }
}
