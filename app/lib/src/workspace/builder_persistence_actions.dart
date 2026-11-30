import 'package:flutter/material.dart';
import 'builder_3d_icon.dart';

class BuilderPersistenceActions extends StatelessWidget {
  const BuilderPersistenceActions({
    super.key,
    required this.onSave,
    required this.onRestore,
    required this.onValidate,
    required this.onExportStl,
    required this.onExport3mf,
    required this.onRepairExport,
    this.compact = false,
  });

  final VoidCallback onSave;
  final VoidCallback onRestore;
  final VoidCallback onValidate;
  final VoidCallback onExportStl;
  final VoidCallback onExport3mf;
  final VoidCallback onRepairExport;
  final bool compact;

  Widget _actionIcon(IconData icon, double size) => Builder3DIcon(
    icon == Icons.save_rounded ? 'save' :
    icon == Icons.restore_rounded ? 'reset' :
    icon == Icons.print_rounded || icon == Icons.inventory_2_outlined ? 'export' : '',
    fallback: icon, size: size,
  );

  @override
  Widget build(BuildContext context) {
    final buttons = <({IconData icon, String tooltip, VoidCallback action})>[
      (icon: Icons.save_rounded, tooltip: 'Save Design', action: onSave),
      (icon: Icons.restore_rounded, tooltip: 'Restore Design', action: onRestore),
      (icon: Icons.fact_check_outlined, tooltip: 'Validate Print', action: onValidate),
      (icon: Icons.print_rounded, tooltip: 'Export STL', action: onExportStl),
      (icon: Icons.inventory_2_outlined, tooltip: 'Export 3MF', action: onExport3mf),
      (icon: Icons.build_circle_outlined, tooltip: 'Repair & Export', action: onRepairExport),
    ];

    if (compact) {
      return Material(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final button in buttons)
                IconButton(
                  tooltip: button.tooltip,
                  onPressed: button.action,
                  icon: _actionIcon(button.icon, 25),
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final button in buttons)
          OutlinedButton.icon(
            onPressed: button.action,
            icon: _actionIcon(button.icon, 24),
            label: Text(button.tooltip),
          ),
      ],
    );
  }
}
