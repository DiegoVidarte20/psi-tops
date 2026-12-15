import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text.dart';
import '../../../../data/api/api_exception.dart';
import '../../../../data/api/plc_api.dart';
import '../../../../data/models/plc_api_models.dart';
import '../../../widgets/app_button.dart';
import '../../../widgets/field_label.dart';
import '../../../widgets/select_field.dart';
import '../../../widgets/text_link.dart';
import 'add_plc_sheet.dart';

/// Resultado del panel: lo que hace falta para dar de alta un equipo por
/// EtherNet/IP (`enip_tags` y `enip` de `POST /plcs`).
class EnipSelection {
  const EnipSelection({
    this.tags = '',
    this.options = const {},
    this.plantPlc = '',
    this.problem,
  });

  /// Lista `nombre;IN|OUT;offset;TIPO[;factor]`, una variable por línea.
  final String tags;

  /// Opciones del gateway: modo, instancias, tamaños, orden de bytes…
  final Map<String, dynamic> options;

  /// PLC lógico del modelo de planta al que se enlaza ("R3A-PLC"); vacío =
  /// un PLC suelto.
  final String plantPlc;

  /// Qué falta (null = listo).
  final String? problem;

  static const empty = EnipSelection(
    problem: 'Escriba las variables del bloque',
  );
}

const _modes = {
  'explicito': 'Explícito · el servidor pide el bloque (TCP 44818)',
  'implicito': 'Implícito · E/S cíclica, el servidor es el scanner (UDP 2222)',
};

const _connections = {
  'exclusive_owner': 'Dueño: el servidor envía las salidas',
  'input_only': 'Solo entrada (con latido)',
  'listen_only': 'Solo escucha (ya hay otro scanner)',
};

const _orders = {
  'big': 'Big · el del S7 (lo normal)',
  'little': 'Little · el gateway invierte cada valor',
  'big_swap': 'Big con palabras cruzadas',
  'little_swap': 'Little con bytes cruzados',
};

/// Datos de un equipo que se lee por EtherNet/IP: un S7-300 por PROFIBUS
/// detrás de un gateway PROFIBUS DP ↔ EtherNet/IP. Por ahí no viajan
/// variables con nombre sino un bloque de bytes, así que hay que decir de
/// qué instancias sale y qué es cada posición. Se puede leer el bloque crudo
/// y comprobar la lista antes de dar de alta nada.
class EnipPanel extends StatefulWidget {
  const EnipPanel({
    super.key,
    required this.api,
    required this.host,
    required this.onChanged,
    this.initialTags = '',
    this.initialOptions = const {},
    this.linkable = true,
  });

  final PlcApi api;
  final String Function() host;
  final ValueChanged<EnipSelection> onChanged;

  /// Edición: lo que el servidor tiene guardado.
  final String initialTags;
  final Map<String, dynamic> initialOptions;

  /// Alta: ofrecer enlazarlo con un PLC del modelo de planta.
  final bool linkable;

  @override
  State<EnipPanel> createState() => _EnipPanelState();
}

class _EnipPanelState extends State<EnipPanel> {
  late final _in = _number('entrada', 100);
  late final _out = _number('salida', 150);
  late final _config = _number('config', 1);
  late final _sizeIn = _number('tam_entrada', 8);
  late final _sizeOut = _number('tam_salida', 8);
  late final _rpi = _number('rpi_ms', 100);
  late final _heartbeat = _number('latido', null);
  late final _tags = TextEditingController(text: widget.initialTags);

  late String _mode = _option('modo', _modes, 'explicito');
  late String _connection = _option('conexion', _connections, 'exclusive_owner');
  late String _order = _option('orden_bytes', _orders, 'big');

  // PLC del modelo de planta sin dar de alta (los S7-300 por PROFIBUS).
  List<PlantPlc> _plantPlcs = const [];
  String _plantPlc = '';

  /// Variables que el modelo espera del PLC elegido: nombre del tag ->
  /// para qué se usa ("STATIC_2" -> "estado_maquina").
  Map<String, String> _expected = const {};

  // Lectura de prueba del bloque.
  bool _reading = false;
  Map<String, dynamic>? _block;
  String? _blockError;

  // Comprobación de la lista.
  bool _checking = false;
  Map<String, dynamic>? _check;
  String? _checkError;

  TextEditingController _number(String key, int? fallback) {
    final v = widget.initialOptions[key];
    final n = v is num && v > 0 ? v.round() : fallback;
    return TextEditingController(text: n == null ? '' : '$n');
  }

  String _option(String key, Map<String, String> allowed, String fallback) {
    final v = '${widget.initialOptions[key] ?? ''}';
    return allowed.containsKey(v) ? v : fallback;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emit();
    });
    if (widget.linkable) _loadPlantPlcs();
  }

  @override
  void dispose() {
    for (final c in [
      _in,
      _out,
      _config,
      _sizeIn,
      _sizeOut,
      _rpi,
      _heartbeat,
      _tags,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _implicit => _mode == 'implicito';
  bool get _owner => _connection == 'exclusive_owner';

  int? _int(TextEditingController c) => int.tryParse(c.text.trim());

  /// Líneas de la lista que cuentan (sin vacías ni comentarios).
  List<String> get _lines => [
    for (final l in _tags.text.split('\n'))
      if (l.trim().isNotEmpty && !l.trim().startsWith('#')) l.trim(),
  ];

  /// Opciones `enip` con lo que hay escrito (lo que falta no se manda).
  Map<String, dynamic> _options() {
    final latido = _int(_heartbeat);
    return {
      'modo': _mode,
      'entrada': ?_int(_in),
      'salida': ?_int(_out),
      'orden_bytes': _order,
      if (_implicit) ...{
        'conexion': _connection,
        'config': ?_int(_config),
        'tam_entrada': ?_int(_sizeIn),
        'tam_salida': ?_int(_sizeOut),
        'rpi_ms': ?_int(_rpi),
        if (!_owner && latido != null) 'latido': latido,
      },
    };
  }

  String? _problem() {
    if (_int(_in) == null) return 'Falta la instancia de entrada';
    if (_int(_out) == null) return 'Falta la instancia de salida';
    if (_implicit) {
      if ((_int(_sizeIn) ?? 0) <= 0) {
        return 'En modo implícito faltan los bytes de la entrada';
      }
      if (_owner && (_int(_sizeOut) ?? 0) <= 0) {
        return 'Como dueño de la conexión faltan los bytes de la salida';
      }
      if (!_owner && (_int(_heartbeat) ?? 0) <= 0) {
        return 'Falta la instancia de latido del gateway';
      }
      final rpi = _int(_rpi);
      if (rpi == null || rpi < 2) return 'RPI: al menos 2 ms';
    }
    if (_lines.isEmpty) return 'Escriba las variables del bloque';
    return null;
  }

  void _emit() => widget.onChanged(
    EnipSelection(
      tags: _lines.join('\n'),
      options: _options(),
      plantPlc: _plantPlc,
      problem: _problem(),
    ),
  );

  /// Algo cambió: se avisa al formulario y se olvidan las pruebas viejas.
  void _changed({bool keepBlock = false}) {
    setState(() {
      if (!keepBlock) {
        _block = null;
        _blockError = null;
      }
      _check = null;
      _checkError = null;
    });
    _emit();
  }

  // ------------------------------------------------- Modelo de planta

  Future<void> _loadPlantPlcs() async {
    try {
      final all = await widget.api.plantPlcs();
      if (!mounted) return;
      setState(() {
        _plantPlcs = [
          for (final p in all)
            if (!p.registered && p.name.isNotEmpty) p,
        ];
      });
    } on ApiException {
      // Backend sin modelo de planta: se da de alta como PLC suelto.
    }
  }

  Future<void> _pickPlantPlc(String name) async {
    setState(() {
      _plantPlc = name;
      _expected = const {};
    });
    _emit();
    if (name.isEmpty) return;
    final plc = _plantPlcs.firstWhere((p) => p.name == name);
    if (plc.machines.isEmpty) return;
    try {
      // Las variables que el modelo lee de ese PLC, con su tag de TIA.
      final detail = await widget.api.plantMachine(plc.machines.first);
      if (!mounted || _plantPlc != name) return;
      final expected = <String, String>{};
      for (final g in detail.machine.groups) {
        for (final f in g.fields) {
          if (f.variable.isEmpty || f.tags.isEmpty) continue;
          // "DB6.STATIC_2" -> "STATIC_2": el modelo los casa por ese nombre.
          expected.putIfAbsent(f.tags.first.split('.').last, () => f.variable);
        }
      }
      setState(() => _expected = expected);
      if (_lines.isEmpty && expected.isNotEmpty) {
        // Plantilla: los nombres son los del modelo; la posición y el tipo
        // dependen del programa del PLC y hay que revisarlos.
        var offset = 0;
        final lines = <String>[];
        for (final tag in expected.keys) {
          lines.add('$tag;IN;$offset;UINT');
          offset += 2;
        }
        _tags.text = lines.join('\n');
        _changed(keepBlock: true);
      }
    } on ApiException {
      // Sin esa ayuda se escribe la lista a mano.
    }
  }

  // ----------------------------------------------------------- Pruebas

  Future<void> _readBlock() async {
    final host = widget.host();
    if (host.isEmpty) {
      setState(() => _blockError = 'Escriba primero la IP del gateway.');
      return;
    }
    setState(() {
      _reading = true;
      _block = null;
      _blockError = null;
    });
    try {
      final r = _implicit
          ? await widget.api.enipTestConnection(host, _options())
          : await widget.api.enipReadAssembly(
              host,
              instance: _int(_in) ?? 100,
              byteOrder: _order,
            );
      if (!mounted) return;
      setState(() {
        // La conexión de E/S puede abrirse y aun así no llegar paquetes.
        if (r['ok'] == false) {
          _blockError = '${r['mensaje'] ?? 'El gateway no envió datos.'}';
        } else {
          _block = r;
        }
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _blockError = e.message);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _checkTags() async {
    if (_lines.isEmpty) return;
    setState(() {
      _checking = true;
      _check = null;
      _checkError = null;
    });
    try {
      final r = await widget.api.enipValidateTags(
        _lines.join('\n'),
        enip: _options(),
      );
      if (mounted) setState(() => _check = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _checkError = e.message);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  // ------------------------------------------------------------- Vista

  @override
  Widget build(BuildContext context) {
    final help = AppText.sans(size: 12, color: AppColors.inkMuted, height: 1.4);

    Widget number(String label, TextEditingController c) => Expanded(
      child: FormInput(
        label: label,
        controller: c,
        digits: true,
        mono: true,
        onChanged: (_) => _changed(),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_plantPlcs.isNotEmpty) ...[
          SelectField<String>(
            label: 'PLC del modelo de planta',
            value: _plantPlc,
            options: {
              '': 'Ninguno · PLC suelto',
              for (final p in _plantPlcs) p.name: p.label,
            },
            onChanged: _pickPlantPlc,
          ),
          const SizedBox(height: 6),
          Text(
            _plantPlc.isEmpty
                ? 'Elija uno para que quede enlazado con sus máquinas en la '
                      'Vista de planta.'
                : _expected.isEmpty
                ? 'Quedará enlazado con sus máquinas en la Vista de planta.'
                : 'El modelo busca estas variables por su nombre: '
                      '${_expected.entries.map((e) => '${e.key} (${e.value})').join(', ')}. '
                      'Revise la posición y el tipo de cada una con quien '
                      'programó el PLC.',
            style: help,
          ),
          const SizedBox(height: 16),
        ],
        SelectField<String>(
          label: 'Modo de lectura',
          value: _mode,
          options: _modes,
          onChanged: (v) {
            _mode = v;
            _changed();
          },
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            number('Instancia de entrada', _in),
            const SizedBox(width: 12),
            number('Instancia de salida', _out),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Las instancias de assembly vienen en el manual del gateway o en su '
          'archivo EDS. Entrada = lo que el PLC envía.',
          style: help,
        ),
        if (_implicit) ...[
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              number('Bytes de entrada', _sizeIn),
              const SizedBox(width: 12),
              number('Bytes de salida', _sizeOut),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              number('Instancia de configuración', _config),
              const SizedBox(width: 12),
              number('RPI (ms)', _rpi),
            ],
          ),
          const SizedBox(height: 16),
          SelectField<String>(
            label: 'Conexión',
            value: _connection,
            options: _connections,
            onChanged: (v) {
              _connection = v;
              _changed();
            },
          ),
          if (!_owner) ...[
            const SizedBox(height: 16),
            FormInput(
              label: 'Instancia de latido',
              controller: _heartbeat,
              digits: true,
              mono: true,
              onChanged: (_) => _changed(),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            'El gateway envía el bloque al servidor por UDP 2222: ese puerto '
            'tiene que estar abierto en el servidor.',
            style: help,
          ),
        ],
        const SizedBox(height: 16),
        SelectField<String>(
          label: 'Orden de bytes',
          value: _order,
          options: _orders,
          onChanged: (v) {
            _order = v;
            _changed();
          },
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            key: const ValueKey('enip-read'),
            label: _reading
                ? 'Leyendo…'
                : (_implicit ? 'Probar la conexión' : 'Leer el bloque de entrada'),
            size: AppButtonSize.sm,
            variant: AppButtonVariant.outlinePrimary,
            icon: const Icon(LucideIcons.search, size: 14),
            onPressed: _reading ? null : _readBlock,
          ),
        ),
        if (_block != null) ...[
          const SizedBox(height: 8),
          _BlockView(_block!),
        ],
        if (_blockError != null) ...[
          const SizedBox(height: 8),
          _Note(_blockError!, error: true),
        ],
        const SizedBox(height: 18),
        const FieldLabel('Variables del bloque'),
        FormInput(
          key: const ValueKey('enip-tags'),
          controller: _tags,
          mono: true,
          fontSize: 12.5,
          minLines: 5,
          maxLines: 10,
          hint: 'estado;IN;0;UINT\nvel_maquina;IN;2;UINT;0.1\nhorometro;IN;4;UINT',
          onChanged: (_) => _changed(keepBlock: true),
        ),
        const SizedBox(height: 6),
        Text(
          'Una por línea: nombre;IN|OUT;byte;TIPO[;factor]. IN = lo que envía '
          'el PLC; OUT = lo que le envía la PC. El factor multiplica el valor '
          'leído (0.1 si la velocidad llega ×10).',
          style: help,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextLink(
            label: _checking ? 'Comprobando…' : 'Comprobar la lista',
            size: 13,
            onTap: _checking ? () {} : _checkTags,
          ),
        ),
        if (_check != null) ...[
          const SizedBox(height: 8),
          _Note(_checkSummary(_check!), error: _check!['ok'] == false),
        ],
        if (_checkError != null) ...[
          const SizedBox(height: 8),
          _Note(_checkError!, error: true),
        ],
      ],
    );
  }

  /// "3 variables · entrada 6 bytes · salida 0 bytes" más los avisos.
  static String _checkSummary(Map<String, dynamic> r) {
    final need = r['bytes_necesarios'];
    final n = r['tags'];
    final avisos = r['avisos'];
    return [
      '${n ?? 0} ${n == 1 ? 'variable' : 'variables'}',
      if (need is Map) 'entrada ${need['entrada'] ?? 0} bytes',
      if (need is Map) 'salida ${need['salida'] ?? 0} bytes',
      if (avisos is List)
        for (final a in avisos) '$a',
    ].join(' · ');
  }
}

/// El bloque crudo que devolvió el gateway: en hex y leído como UInt.
class _BlockView extends StatelessWidget {
  const _BlockView(this.block);

  final Map<String, dynamic> block;

  @override
  Widget build(BuildContext context) {
    final uint = block['uint16'];
    final mono = AppText.mono(size: 12.5);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'El gateway respondió · ${block['bytes'] ?? '?'} bytes',
            style: AppText.sans(size: 12.5, weight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          SelectableText('Hex: ${block['hex'] ?? '—'}', style: mono),
          if (uint is List)
            SelectableText('UInt: ${uint.join(' · ')}', style: mono),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: error ? AppColors.stopSoft : AppColors.runSoft,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: AppText.sans(
        size: 12.5,
        color: error ? AppColors.stopStrong : AppColors.runStrong,
      ),
    ),
  );
}
