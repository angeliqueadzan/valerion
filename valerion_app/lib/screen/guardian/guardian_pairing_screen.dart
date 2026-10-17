import 'package:flutter/material.dart';
import '../../config/theme.dart';
import '../../service/api_service.dart';
import '../../widget/neumorphic_widgets.dart';

class GuardianPairingScreen extends StatefulWidget {
  final VoidCallback onAlreadyPaired;
  final void Function(String heartWarriorId) onLinked;

  /// True when this screen was pushed from the Profile tab to link a 2nd/3rd
  /// HW (as opposed to the one-time onboarding step in _RoleFlow). Skips the
  /// "already paired?" auto-redirect — being already paired is exactly why
  /// the Guardian is here — and shows a back button so the Guardian can
  /// cancel out without entering a code.
  final bool isAddingAnother;

  const GuardianPairingScreen({
    super.key,
    required this.onAlreadyPaired,
    required this.onLinked,
    this.isAddingAnother = false,
  });

  @override
  State<GuardianPairingScreen> createState() => _GuardianPairingScreenState();
}

class _GuardianPairingScreenState extends State<GuardianPairingScreen> {
  final _api = ApiService();
  final _codeController = TextEditingController();
  bool _checkingStatus = true;
  bool _linking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isAddingAnother) {
      _checkingStatus = false;
    } else {
      _checkStatus();
    }
  }

  // A Guardian may have more than one linked HW (up to the cap of 3), so
  // "already paired" is no longer a single paired/unpaired flag — it's
  // whether the linked-HW list is non-empty.
  Future<void> _checkStatus() async {
    try {
      final resp = await _api.get('/guardian/heart-warriors');
      final list = resp['data'] as List? ?? [];
      if (list.isNotEmpty) {
        widget.onAlreadyPaired();
        return;
      }
    } catch (_) {
      // If the status check fails, fall through to showing the pairing form.
    }
    if (mounted) setState(() => _checkingStatus = false);
  }

  Future<void> _link() async {
    final code = _codeController.text.trim().toUpperCase();
    if (code.length != 6) {
      setState(() => _error = 'Kode harus 6 karakter.');
      return;
    }

    setState(() {
      _linking = true;
      _error = null;
    });

    try {
      final resp = await _api.post('/pairing/link', {'code': code});
      final heartWarriorId = resp['heart_warrior_id'] as String?;
      if (heartWarriorId == null || heartWarriorId.isEmpty) {
        setState(() {
          _error = 'Gagal terhubung. Coba lagi.';
          _linking = false;
        });
        return;
      }
      widget.onLinked(heartWarriorId);
    } on ApiException catch (e) {
      setState(() {
        _error = e.message.isNotEmpty ? e.message : 'Kode tidak valid';
        _linking = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Gagal terhubung. Periksa koneksi Anda.';
        _linking = false;
      });
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              color: ValerionTheme.white,
              child: Row(
                children: [
                  if (widget.isAddingAnother) ...[
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: ValerionTheme.darkText),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 4),
                  ],
                  const Text('Valerion Guardian', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: ValerionTheme.darkText)),
                ],
              ),
            ),
            Expanded(
              child: _checkingStatus
                  ? const Center(child: CircularProgressIndicator(color: ValerionTheme.deepTeal))
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Container(
                          padding: const EdgeInsets.all(28),
                          decoration: BoxDecoration(
                            color: ValerionTheme.white,
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: ValerionTheme.neumorphicShadow,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.link, size: 56, color: ValerionTheme.deepTeal),
                              const SizedBox(height: 16),
                              const Text(
                                'Masukkan kode dari Heart Warrior Anda',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: ValerionTheme.darkText),
                              ),
                              const SizedBox(height: 24),
                              Container(
                                decoration: BoxDecoration(
                                  color: ValerionTheme.softWhite,
                                  borderRadius: BorderRadius.circular(16),
                                  boxShadow: ValerionTheme.neumorphicInsetShadow,
                                ),
                                child: TextField(
                                  controller: _codeController,
                                  textAlign: TextAlign.center,
                                  textCapitalization: TextCapitalization.characters,
                                  maxLength: 6,
                                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, letterSpacing: 6, color: ValerionTheme.deepTeal),
                                  decoration: const InputDecoration(
                                    counterText: '',
                                    hintText: 'ABC123',
                                    border: InputBorder.none,
                                    contentPadding: EdgeInsets.symmetric(vertical: 20),
                                  ),
                                ),
                              ),
                              if (_error != null) ...[
                                const SizedBox(height: 12),
                                Text(_error!, style: const TextStyle(color: ValerionTheme.coralRedDark, fontSize: 14)),
                              ],
                              const SizedBox(height: 24),
                              PrimaryGradientButton(
                                label: _linking ? 'MENGHUBUNGKAN...' : 'HUBUNGKAN',
                                radius: 16,
                                height: 64,
                                onPressed: _linking ? null : _link,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
