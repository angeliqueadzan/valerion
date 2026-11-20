import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// Static help for the Guardian. Deliberately content-only: no forms, no API
/// calls, no state. Answers the four questions a Guardian actually asks when
/// something looks wrong — and points at the in-app path that can fix each
/// one, instead of promising a feature that does not exist.
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(title: const Text('Bantuan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          _HelpSection(
            title: 'SOS atau peringatan tidak masuk',
            body: 'Pastikan notifikasi Valerion diizinkan di pengaturan '
                'perangkat, dan baterai aplikasi tidak dibatasi (Android '
                'kadang menghentikan aplikasi di latar belakang). Buka '
                '"Pengaturan Notifikasi" di halaman Profil untuk memeriksa.',
          ),
          _HelpSection(
            title: 'Pengingat obat tidak berbunyi',
            body: 'Periksa Mode Senyap di aplikasi Heart Warrior. Mode Senyap '
                'membuat pengingat obat tampil tanpa suara, tetapi countdown '
                'SOS dan Yellow Alert tetap berbunyi.',
          ),
          _HelpSection(
            title: 'Memasangkan Heart Warrior',
            body: 'Minta Heart Warrior membuka menu pasangan dan membacakan '
                'kode 6 karakter. Kode berlaku 15 menit dan hanya bisa dipakai '
                'sekali. Satu Guardian dapat memantau maksimal 3 Heart '
                'Warrior.',
          ),
          _HelpSection(
            title: 'Mengelola data kesehatan',
            body: 'Data kesehatan hanya dapat diubah oleh Guardian melalui '
                'menu "Edit Data Kesehatan" dan "Kelola Obat" di halaman '
                'Profil.',
          ),
        ],
      ),
    );
  }
}

class _HelpSection extends StatelessWidget {
  final String title;
  final String body;
  const _HelpSection({required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: ValerionTheme.darkText)),
          const SizedBox(height: 6),
          Text(body,
              style: const TextStyle(
                  fontSize: 16, height: 1.45, color: ValerionTheme.darkText)),
        ],
      ),
    );
  }
}
