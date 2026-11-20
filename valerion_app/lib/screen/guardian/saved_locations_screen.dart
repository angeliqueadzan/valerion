import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../config/theme.dart';
import '../../model/saved_location.dart';
import '../../service/api_service.dart';
import 'location_picker_screen.dart';

const _categoryLabels = {
  'home': 'Rumah',
  'office': 'Kantor',
  'hospital': 'Rumah Sakit',
  'custom': 'Lainnya',
};

const _categoryIcons = {
  'home': Icons.home,
  'office': Icons.business,
  'hospital': Icons.local_hospital,
  'custom': Icons.place,
};

const _categoryColors = {
  'home': ValerionTheme.deepTeal,
  'office': ValerionTheme.mutedText,
  'hospital': ValerionTheme.coralRed,
  'custom': ValerionTheme.warningYellow,
};

class SavedLocationsScreen extends StatefulWidget {
  /// The linked HW whose locations are managed. Sent on every call — a
  /// Guardian may have up to 3 HWs and the backend ownership-checks the id.
  final String heartWarriorId;

  const SavedLocationsScreen({super.key, required this.heartWarriorId});

  @override
  State<SavedLocationsScreen> createState() => _SavedLocationsScreenState();
}

class _SavedLocationsScreenState extends State<SavedLocationsScreen> {
  final _api = ApiService();
  bool _loading = true;
  String? _error;
  List<SavedLocation> _locations = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await _api.get(
          '/guardian/saved-locations?heart_warrior_id=${widget.heartWarriorId}');
      final list = resp['data'] as List? ?? [];
      if (!mounted) return;
      setState(() {
        _locations = list
            .map((e) => SavedLocation.fromJson(e as Map<String, dynamic>))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat lokasi tersimpan.';
        _loading = false;
      });
    }
  }

  bool get _hasHome => _locations.any((l) => l.category == 'home');

  Future<void> _delete(SavedLocation location) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Hapus lokasi?',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text('${location.name} akan dihapus dari daftar lokasi.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('BATAL')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: ValerionTheme.coralRed),
            child: const Text('HAPUS'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _api.delete('/guardian/saved-locations/${location.id}'
          '?heart_warrior_id=${widget.heartWarriorId}');
      if (!mounted) return;
      setState(() => _locations.removeWhere((l) => l.id == location.id));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal menghapus: $e')),
      );
    }
  }

  Future<void> _openAddSheet() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _AddLocationSheet(
        hasHome: _hasHome,
        api: _api,
        heartWarriorId: widget.heartWarriorId,
      ),
    );
    if (added == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<SavedLocation>>{};
    for (final l in _locations) {
      grouped.putIfAbsent(l.category, () => []).add(l);
    }
    const order = ['home', 'office', 'hospital', 'custom'];

    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      appBar: AppBar(title: const Text('Kelola Lokasi')),
      floatingActionButton: FloatingActionButton(
        onPressed: _openAddSheet,
        backgroundColor: ValerionTheme.deepTeal,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: ValerionTheme.deepTeal))
          : _error != null
              ? Center(
                  child: Text(_error!,
                      style: const TextStyle(
                          color: ValerionTheme.coralRedDark, fontSize: 16)))
              : _locations.isEmpty
                  ? const Center(
                      child: Text('Belum ada lokasi tersimpan',
                          style: TextStyle(
                              fontSize: 16, color: ValerionTheme.mutedText)))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                      children: [
                        for (final cat in order)
                          if (grouped[cat] != null) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                              child: Text(
                                _categoryLabels[cat]!,
                                style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: ValerionTheme.mutedText,
                                    letterSpacing: 0.5),
                              ),
                            ),
                            for (final l in grouped[cat]!)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: ValerionTheme.white,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: ValerionTheme.neumorphicShadow,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                          color: _categoryColors[cat]!
                                              .withValues(alpha: 0.15),
                                          shape: BoxShape.circle),
                                      child: Icon(_categoryIcons[cat],
                                          color: _categoryColors[cat],
                                          size: 22),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(l.name,
                                          style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w600,
                                              color: ValerionTheme.darkText)),
                                    ),
                                    cat == 'home'
                                        ? Tooltip(
                                            message:
                                                'Rumah tidak dapat dihapus',
                                            child: Icon(Icons.delete_outline,
                                                color:
                                                    ValerionTheme.placeholder),
                                          )
                                        : IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline,
                                                color: ValerionTheme.coralRed),
                                            onPressed: () => _delete(l),
                                          ),
                                  ],
                                ),
                              ),
                          ],
                      ],
                    ),
    );
  }
}

class _AddLocationSheet extends StatefulWidget {
  final bool hasHome;
  final ApiService api;
  final String heartWarriorId;
  const _AddLocationSheet({
    required this.hasHome,
    required this.api,
    required this.heartWarriorId,
  });

  @override
  State<_AddLocationSheet> createState() => _AddLocationSheetState();
}

class _AddLocationSheetState extends State<_AddLocationSheet> {
  /// Fallback camera when no coordinates have been chosen yet (Bandung).
  static final _defaultTarget = LatLng(-6.9147, 107.6098);

  final _nameController = TextEditingController();
  final _latController = TextEditingController();
  final _lngController = TextEditingController();
  String _category = 'custom';
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // L10: Home is required. Lock the category until a home exists so a
    // Guardian cannot end up with only an office location.
    _category = widget.hasHome ? 'office' : 'home';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  /// Fills the coordinate fields with the HW's last reported position, so
  /// the Guardian never has to type decimal degrees (FR-24 usability).
  Future<void> _useHeartWarriorLocation() async {
    try {
      final resp = await widget.api.get(
          '/guardian/heart-warrior-location?heart_warrior_id=${widget.heartWarriorId}');
      final lat = (resp['latitude'] as num?)?.toDouble();
      final lng = (resp['longitude'] as num?)?.toDouble();
      if (!mounted) return;
      if (lat == null || lng == null) {
        setState(() => _error = 'Lokasi Heart Warrior tidak terbaca.');
        return;
      }
      _applyCoordinates(LatLng(lat, lng));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.statusCode == 404
          ? 'Heart Warrior belum pernah mengirim lokasi.'
          : 'Gagal mengambil lokasi Heart Warrior.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Gagal mengambil lokasi Heart Warrior.');
    }
  }

  /// Opens the tap-to-pick map. The coordinate fields stay editable as the
  /// only path when map tiles are unavailable (empty MAPS_API_KEY build).
  Future<void> _pickOnMap() async {
    final picked = await Navigator.push<LatLng>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          initialTarget: _currentTarget() ?? _defaultTarget,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _applyCoordinates(picked);
  }

  LatLng? _currentTarget() {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());
    if (lat == null || lng == null) return null;
    return LatLng(lat, lng);
  }

  void _applyCoordinates(LatLng point) {
    setState(() {
      _latController.text = point.latitude.toStringAsFixed(6);
      _lngController.text = point.longitude.toStringAsFixed(6);
      _error = null;
    });
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());

    if (name.isEmpty || lat == null || lng == null) {
      setState(() => _error = 'Isi nama dan koordinat lokasi dengan benar.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.post(
          '/guardian/saved-locations?heart_warrior_id=${widget.heartWarriorId}',
          {
        'name': name,
        'category': _category,
        'latitude': lat,
        'longitude': lng,
      });
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Gagal menyimpan: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: ValerionTheme.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Tambah Lokasi',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: ValerionTheme.darkText)),
              const SizedBox(height: 16),
              TextField(
                controller: _nameController,
                decoration: ValerionTheme.neumorphicInput(
                    labelText: 'Nama Lokasi', hintText: 'cth. Rumah Pak Kanto'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.my_location, size: 18),
                      label: const Text('Pakai lokasi HW',
                          style: TextStyle(fontSize: 13)),
                      style: OutlinedButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 8)),
                      onPressed: _useHeartWarriorLocation,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.place, size: 18),
                      label: const Text('Pilih di peta',
                          style: TextStyle(fontSize: 13)),
                      style: OutlinedButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 8)),
                      onPressed: _pickOnMap,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!widget.hasHome)
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color:
                        ValerionTheme.warningYellow.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.home,
                          size: 20, color: ValerionTheme.darkText),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Kategori: Rumah (wajib ditambahkan lebih dulu)',
                          style: TextStyle(
                              fontSize: 14, color: ValerionTheme.darkText),
                        ),
                      ),
                    ],
                  ),
                )
              else
                DropdownButtonFormField<String>(
                  value: _category,
                  decoration:
                      ValerionTheme.neumorphicInput(labelText: 'Kategori'),
                  items: const [
                    DropdownMenuItem(
                        value: 'office', child: Text('Kantor')),
                    DropdownMenuItem(
                        value: 'hospital', child: Text('Rumah Sakit')),
                    DropdownMenuItem(
                        value: 'custom', child: Text('Lainnya')),
                  ],
                  onChanged: (v) => setState(() => _category = v ?? 'custom'),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _latController,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true, signed: true),
                      decoration: ValerionTheme.neumorphicInput(
                          labelText: 'Latitude', hintText: '-6.9147'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _lngController,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true, signed: true),
                      decoration: ValerionTheme.neumorphicInput(
                          labelText: 'Longitude', hintText: '107.6098'),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!,
                    style: const TextStyle(
                        color: ValerionTheme.coralRedDark, fontSize: 14)),
              ],
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Text('Simpan'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
