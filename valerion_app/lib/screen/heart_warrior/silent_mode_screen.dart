import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/silent_mode_provider.dart';
import '../../widget/ios_widgets.dart';

/// FR-25 Mode Senyap, on its own page so it can be explained instead of
/// squeezed into one line on the home screen. States what it turns off, and
/// what keeps running: Silent Mode mutes Vale's voice and the
/// medication-reminder tone only (see [SilentModeProvider]).
class SilentModeScreen extends StatelessWidget {
  const SilentModeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final silent = context.watch<SilentModeProvider>();
    final on = silent.isSilentMode;

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(title: const Text('Mode Senyap')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // Status + the one control. The whole card toggles, so the target is
          // as large as the card, and the state is written out in words.
          Semantics(
            toggled: on,
            label: 'Mode Senyap, ${on ? 'aktif' : 'mati'}',
            child: Material(
              color: ValerionTheme.white,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.read<SilentModeProvider>().toggle(),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: ValerionTheme.cardBorder,
                  ),
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      TintedIcon(
                        icon: on
                            ? Icons.notifications_off_rounded
                            : Icons.notifications_active_rounded,
                        color: on
                            ? ValerionTheme.refTeal
                            : ValerionTheme.mutedText,
                        size: 88,
                        iconSize: 48,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        on ? 'Mode Senyap AKTIF' : 'Mode Senyap MATI',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: ValerionTheme.darkText,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        on
                            ? 'Ponsel tidak bersuara untuk Vale dan pengingat obat.'
                            : 'Vale dan pengingat obat bersuara seperti biasa.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 19,
                          height: 1.35,
                          color: ValerionTheme.mutedText,
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(
                            child: Text('Aktifkan Mode Senyap',
                                style: TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: ValerionTheme.darkText,
                                )),
                          ),
                          ValerionSwitch(
                            value: on,
                            onChanged: (_) =>
                                context.read<SilentModeProvider>().toggle(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          const Text('Apa itu Mode Senyap?',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: ValerionTheme.darkText,
              )),
          const SizedBox(height: 6),
          const Text(
            'Untuk saat Anda butuh tenang, misalnya sedang istirahat atau di '
            'tempat ibadah. Hanya suara yang tidak mendesak yang dimatikan.',
            style: TextStyle(
                fontSize: 19, height: 1.4, color: ValerionTheme.mutedText),
          ),
          const SizedBox(height: 22),
          const _SectionLabel('SAAT AKTIF, INI DIMATIKAN'),
          const SizedBox(height: 8),
          const GroupedSection(
            children: [
              GroupedRow(
                icon: Icons.volume_off_rounded,
                tint: ValerionTheme.mutedText,
                title: 'Suara Vale',
                subtitle: 'Vale tidak berbicara. Jawabannya tetap tampil '
                    'sebagai tulisan di layar.',
              ),
              GroupedRow(
                icon: Icons.alarm_off_rounded,
                tint: ValerionTheme.mutedText,
                title: 'Bunyi pengingat obat',
                subtitle: 'Pengingat tetap muncul di layar, hanya tanpa bunyi.',
              ),
            ],
          ),
          const SizedBox(height: 22),
          const _SectionLabel('INI SELALU TETAP BERJALAN'),
          const SizedBox(height: 8),
          const GroupedSection(
            children: [
              GroupedRow(
                icon: Icons.warning_amber_rounded,
                tint: ValerionTheme.refCoralDeep,
                title: 'Alarm SOS dan peringatan jatuh',
                subtitle: 'Layar peringatan tetap muncul dan SOS tetap dikirim. Alarm jatuh tetap berbunyi walau Mode Senyap aktif.',
              ),
              GroupedRow(
                icon: Icons.sensors_rounded,
                tint: ValerionTheme.refTeal,
                title: 'Deteksi jatuh dan lokasi',
                subtitle: 'Tetap berjalan, Guardian tetap bisa memantau Anda.',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Text(text,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: 1,
            color: ValerionTheme.mutedText,
          )),
    );
  }
}
