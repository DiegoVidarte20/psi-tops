import 'package:flutter/material.dart';
import 'shifts_tab.dart';
import 'users_tab.dart';

enum ConfigTab { turnos, usuarios }

/// Pestañas "Turnos" y "Usuarios" (Variables por máquina: MachineVariablesTab).
/// Las dos leen de la API: no hay turnos ni usuarios en duro.
class ConfigTables extends StatelessWidget {
  const ConfigTables({super.key, required this.tab});

  final ConfigTab tab;

  @override
  Widget build(BuildContext context) => switch (tab) {
    ConfigTab.turnos => const ShiftsTab(),
    ConfigTab.usuarios => const UsersTab(),
  };
}
