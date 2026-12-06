import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../widget/ios_widgets.dart';

/// Symptoms the Heart Warrior can report from the manual Yellow Alert button
/// (the L6 fallback path). The chosen labels are sent to the backend as the
/// free-text `symptoms` field, which the Guardian already sees on the
/// timeline and in the notification, so no API change is needed.
///
/// The list is a proposal for the pre-syncope scope of Yellow Alert (FR-07);
/// it is not a clinical triage and must be validated with the supervisors.
const List<String> kYellowAlertSymptoms = [
  'Pusing',
  'Lemas',
  'Hampir pingsan',
  'Jantung berdebar',
  'Sesak napas',
  'Gejala lain',
];

/// Joins the selected symptoms in the fixed list order, so the same selection
/// always produces the same string regardless of tap order.
String joinSelectedSymptoms(Set<String> selected) => kYellowAlertSymptoms
    .where(selected.contains)
    .join(', ');

/// Full-screen picker. Pops with the joined symptom string when the HW presses
/// "BERI TAHU GUARDIAN" (that press is the confirmation required by L6), or
/// with `null` when they go back to the home screen.
class SymptomPickerScreen extends StatefulWidget {
  const SymptomPickerScreen({super.key});

  @override
  State<SymptomPickerScreen> createState() => _SymptomPickerScreenState();
}

class _SymptomPickerScreenState extends State<SymptomPickerScreen> {
  final Set<String> _selected = {};

  void _toggle(String label) {
    setState(() {
      if (!_selected.remove(label)) _selected.add(label);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Column(
          children: [
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(left: 8, top: 4),
                child: PageBackButton(),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                children: [
                  const Text('Apa yang Anda rasakan?',
                      style: TextStyle(
                          fontSize: 34,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                          color: ValerionTheme.darkText)),
                  const SizedBox(height: 8),
                  const Text(
                      'Pilih satu atau lebih. Guardian Anda akan diberi tahu.',
                      style: TextStyle(
                          fontSize: 20,
                          height: 1.35,
                          color: ValerionTheme.mutedText)),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: ValerionTheme.refCoralDeep.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            color: ValerionTheme.refCoralDeep, size: 30),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Nyeri dada hebat atau sesak berat? '
                            'Jangan lapor di sini. Kembali ke Beranda dan tekan tombol SOS.',
                            style: TextStyle(
                                fontSize: 18,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                color: ValerionTheme.darkText),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  for (final label in kYellowAlertSymptoms) ...[
                    _SymptomTile(
                      label: label,
                      selected: _selected.contains(label),
                      onTap: () => _toggle(label),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Column(
                children: [
                  DialogActionButton(
                    label: 'BERI TAHU GUARDIAN',
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.of(context)
                            .pop(joinSelectedSymptoms(_selected)),
                  ),
                  const SizedBox(height: 12),
                  DialogActionButton(
                    label: 'KEMBALI KE BERANDA',
                    kind: DialogActionKind.secondary,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SymptomTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SymptomTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected
            ? ValerionTheme.refTeal.withValues(alpha: 0.10)
            : ValerionTheme.white,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 76),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: selected ? ValerionTheme.refTeal : ValerionTheme.hairline,
                width: selected ? 2 : 0.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                          color: ValerionTheme.darkText)),
                ),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 34,
                  color: selected
                      ? ValerionTheme.refTeal
                      : ValerionTheme.placeholder,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
