import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/plc_api_models.dart';

/// Últimos PLC y valores de tags guardados en el dispositivo.
class CachedPlcState {
  const CachedPlcState({
    required this.plcs,
    required this.tags,
    required this.savedAt,
  });

  final List<PlcInfo> plcs;
  final List<LiveTag> tags;
  final DateTime savedAt;

  Map<String, dynamic> toJson() => {
    'v': 1,
    'saved_at': savedAt.toUtc().toIso8601String(),
    'plcs': [for (final p in plcs) p.toCacheJson()],
    'tags': [for (final t in tags) t.toCacheJson()],
  };

  static CachedPlcState? fromJson(Object? json) {
    if (json is! Map) return null;
    final plcs = json['plcs'];
    final tags = json['tags'];
    return CachedPlcState(
      plcs: [
        if (plcs is List)
          for (final p in plcs)
            if (p is Map) PlcInfo.fromJson(p),
      ],
      tags: [
        if (tags is List)
          for (final t in tags)
            if (t is Map) LiveTag.fromJson(t),
      ],
      savedAt:
          DateTime.tryParse('${json['saved_at']}')?.toLocal() ?? DateTime.now(),
    );
  }
}

/// Dónde se guardan los últimos valores para que sobrevivan al cerrar la app
/// o al recargar la web (F5). Es por dispositivo: cada celular o navegador
/// guarda lo último que él alcanzó a ver.
abstract class TagCache {
  Future<CachedPlcState?> load();
  Future<void> save(CachedPlcState state);
}

/// Guardado con `shared_preferences` (localStorage en web, SharedPreferences
/// en Android). Cualquier error se ignora: la caché nunca debe romper la app.
class PrefsTagCache implements TagCache {
  PrefsTagCache({this.maxTags = 5000});

  static const key = 'psi_tops.ultimos_valores.v1';

  /// Tope para no llenar el almacenamiento del navegador (~5 MB).
  final int maxTags;

  @override
  Future<CachedPlcState?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      return CachedPlcState.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(CachedPlcState state) async {
    try {
      final limited = state.tags.length <= maxTags
          ? state
          : CachedPlcState(
              plcs: state.plcs,
              tags: state.tags.take(maxTags).toList(),
              savedAt: state.savedAt,
            );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(limited.toJson()));
    } catch (_) {
      // Sin espacio o almacenamiento bloqueado: se sigue sin caché.
    }
  }
}

/// Caché en memoria (para tests).
class MemoryTagCache implements TagCache {
  String? _json;
  int saves = 0;

  bool get isEmpty => _json == null;

  @override
  Future<CachedPlcState?> load() async =>
      _json == null ? null : CachedPlcState.fromJson(jsonDecode(_json!));

  @override
  Future<void> save(CachedPlcState state) async {
    saves++;
    _json = jsonEncode(state.toJson());
  }
}
