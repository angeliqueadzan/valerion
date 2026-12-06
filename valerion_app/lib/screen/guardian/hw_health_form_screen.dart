import 'package:flutter/material.dart';
import '../../config/theme.dart';
import '../../model/heart_warrior_profile.dart';
import '../../service/api_service.dart';
import '../../widget/neumorphic_widgets.dart';
import '../../widget/suggest_field.dart';

class HwHealthFormScreen extends StatefulWidget {
  final String heartWarriorId;
  final VoidCallback onSubmitted;

  /// When set, this is an edit of an already-paired HW's health data
  /// (Guardian app "Edit Data Kesehatan") rather than the first-time form
  /// shown right after pairing — all fields, including comorbidities and
  /// allergies, are pre-filled from it.
  final HeartWarriorProfile? existing;

  const HwHealthFormScreen({
    super.key,
    required this.heartWarriorId,
    required this.onSubmitted,
    this.existing,
  });

  @override
  State<HwHealthFormScreen> createState() => _HwHealthFormScreenState();
}

class _HwHealthFormScreenState extends State<HwHealthFormScreen> {
  final _api = ApiService();
  final _nameController = TextEditingController();
  final _ageController = TextEditingController();
  final _addressController = TextEditingController();
  final _allergyInputController = TextEditingController();

  static const _diagnosisOptions = [
    'Gagal Jantung',
    'Penyakit Jantung Koroner',
    'Fibrilasi Atrium',
    'Hipertensi',
    'Lainnya'
  ];
  late String _diagnosis;

  static const _comorbidOptions = [
    'Diabetes',
    'Hipertensi',
    'Gagal Ginjal',
    'Stroke',
    'Lainnya'
  ];
  final Set<String> _selectedComorbidities = {};
  final _comorbidOtherController = TextEditingController();

  final List<String> _allergies = [];
  static const _allergySuggestions = [
    'Penisilin', 'Amoksisilin', 'Sefalosporin', 'Sulfa', 'Aspirin',
    'Ibuprofen', 'Parasetamol', 'Kontras iodin', 'Obat bius', 'Lateks',
    'Udang', 'Kepiting', 'Ikan laut', 'Telur', 'Susu sapi', 'Kacang tanah',
    'Kedelai', 'Gandum', 'Debu', 'Bulu hewan', 'Sengatan lebah',
  ];

  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _diagnosis = _diagnosisOptions.first;
    if (existing != null) {
      _nameController.text = existing.fullName;
      _ageController.text = existing.age?.toString() ?? '';
      _addressController.text = existing.homeAddress ?? '';
      if (existing.primaryDiagnosis != null &&
          _diagnosisOptions.contains(existing.primaryDiagnosis)) {
        _diagnosis = existing.primaryDiagnosis!;
      }
      _allergies.addAll(existing.allergies);
      for (final c in existing.comorbidities) {
        if (_comorbidOptions.contains(c)) {
          _selectedComorbidities.add(c);
        } else {
          // Entered previously via the free-text "Lainnya" field — the UI
          // only has one such field, so the last non-matching value wins
          // if there were somehow more than one.
          _selectedComorbidities.add('Lainnya');
          _comorbidOtherController.text = c;
        }
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _ageController.dispose();
    _addressController.dispose();
    _allergyInputController.dispose();
    _comorbidOtherController.dispose();
    super.dispose();
  }

  void _toggleComorbidity(String value) {
    setState(() {
      _selectedComorbidities.contains(value)
          ? _selectedComorbidities.remove(value)
          : _selectedComorbidities.add(value);
    });
  }

  void _addAllergy() {
    final text = _allergyInputController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      if (!_allergies.contains(text)) _allergies.add(text);
      _allergyInputController.clear();
    });
  }

  void _removeAllergy(String value) {
    setState(() => _allergies.remove(value));
  }

  Future<void> _submit() async {
    if (_nameController.text.trim().isEmpty) {
      setState(() => _error = 'Nama Heart Warrior wajib diisi.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    final comorbidities =
        _selectedComorbidities.where((c) => c != 'Lainnya').toList();
    if (_selectedComorbidities.contains('Lainnya') &&
        _comorbidOtherController.text.trim().isNotEmpty) {
      comorbidities.add(_comorbidOtherController.text.trim());
    }

    try {
      await _api.put('/heart-warrior/profile?heart_warrior_id=${widget.heartWarriorId}', {
        'full_name': _nameController.text.trim(),
        'age': int.tryParse(_ageController.text.trim()) ?? 0,
        'primary_diagnosis': _diagnosis,
        'comorbidities': comorbidities,
        'allergies': _allergies,
        'home_address': _addressController.text.trim(),
      });
      widget.onSubmitted();
    } on ApiException catch (e) {
      setState(() =>
          _error = e.message.isNotEmpty ? e.message : 'Gagal menyimpan data.');
    } catch (e) {
      setState(
          () => _error = 'Gagal terhubung ke server. Periksa koneksi Anda.');
    }

    setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(
          title: Text(widget.existing != null
              ? 'Edit Data Kesehatan'
              : 'Data Kesehatan Heart Warrior')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Lengkapi data kesehatan Heart Warrior yang baru saja terhubung dengan Anda.',
                      style: TextStyle(
                          fontSize: 16, color: ValerionTheme.mutedText),
                    ),
                    const SizedBox(height: 24),
                    const Text('Nama Heart Warrior',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _nameController,
                      decoration: ValerionTheme.neumorphicInput(
                          hintText: 'Nama lengkap'),
                    ),
                    const SizedBox(height: 20),
                    const Text('Usia',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _ageController,
                      keyboardType: TextInputType.number,
                      decoration:
                          ValerionTheme.neumorphicInput(hintText: 'Contoh: 68'),
                    ),
                    const SizedBox(height: 20),
                    const Text('Diagnosis Utama',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: ValerionTheme.white,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _diagnosis,
                          isExpanded: true,
                          items: _diagnosisOptions
                              .map((d) =>
                                  DropdownMenuItem(value: d, child: Text(d)))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _diagnosis = v ?? _diagnosis),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text('Penyakit Penyerta',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: _comorbidOptions.map((c) {
                        final selected = _selectedComorbidities.contains(c);
                        return TactileTap(
                          onTap: () => _toggleComorbidity(c),
                          borderRadius: BorderRadius.circular(12),
                          // NFR-04: explicit 48 dp tap target. Padding alone
                          // gave ~43 dp (16 sp label + 2 x 12); the box grows,
                          // the 16 sp label does not shrink.
                          child: SizedBox(
                            height: 48,
                            child: Ink(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              decoration: BoxDecoration(
                                color: selected
                                    ? ValerionTheme.refTeal
                                    : ValerionTheme.white,
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: selected
                                    ? null
                                    : ValerionTheme.neumorphicShadow,
                              ),
                              child: Center(
                                child: Text(c,
                                    style: TextStyle(
                                        fontSize: 16,
                                        color: selected
                                            ? Colors.white
                                            : ValerionTheme.darkText,
                                        fontWeight: FontWeight.w500)),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    if (_selectedComorbidities.contains('Lainnya')) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _comorbidOtherController,
                        decoration: ValerionTheme.neumorphicInput(
                            hintText: 'Sebutkan penyakit penyerta lainnya'),
                      ),
                    ],
                    const SizedBox(height: 20),
                    const Text('Alergi',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: SuggestField(
                            controller: _allergyInputController,
                            suggestions: _allergySuggestions,
                            hintText: 'Contoh: Penisilin',
                            onSelected: (_) => _addAllergy(),
                            onSubmitted: (_) => _addAllergy(),
                          ),
                        ),
                        const SizedBox(width: 12),
                        NeumorphicButton(
                          onTap: _addAllergy,
                          radius: 16,
                          padding: const EdgeInsets.all(18),
                          child: const Icon(Icons.add,
                              color: ValerionTheme.refTeal),
                        ),
                      ],
                    ),
                    if (_allergies.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _allergies
                            .map((a) => Chip(
                                  label: Text(a),
                                  onDeleted: () => _removeAllergy(a),
                                  backgroundColor: ValerionTheme.coralRed
                                      .withValues(alpha: 0.1),
                                ))
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 20),
                    const Text('Alamat Rumah',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: ValerionTheme.darkText)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _addressController,
                      maxLines: 2,
                      decoration: ValerionTheme.neumorphicInput(
                          hintText: 'Alamat lengkap tempat tinggal'),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!,
                          style: const TextStyle(
                              color: ValerionTheme.coralRedDark, fontSize: 14)),
                    ],
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
              child: PrimaryGradientButton(
                label: _submitting
                    ? 'MENYIMPAN...'
                    : (widget.existing != null
                        ? 'SIMPAN PERUBAHAN'
                        : 'SIMPAN & LANJUTKAN'),
                radius: 16,
                height: 64,
                onPressed: _submitting ? null : _submit,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
