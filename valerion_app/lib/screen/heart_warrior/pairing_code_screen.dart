import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../config/theme.dart';
import '../../service/api_service.dart';
import '../../widget/neumorphic_widgets.dart';

class PairingCodeScreen extends StatefulWidget {
  final VoidCallback onContinue;
  const PairingCodeScreen({super.key, required this.onContinue});

  @override
  State<PairingCodeScreen> createState() => _PairingCodeScreenState();
}

class _PairingCodeScreenState extends State<PairingCodeScreen> {
  final _api = ApiService();
  bool _loading = true;
  String? _code;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCode();
  }

  Future<void> _loadCode() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final status = await _api.get('/pairing/status');
      if (status['paired'] == true) {
        widget.onContinue();
        return;
      }

      final resp = await _api.get('/pairing/my-code');
      if (!mounted) return;
      setState(() {
        _code = resp['code'] as String?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // Surface the backend message (e.g. "already paired") instead of a
        // generic string — pairing failures are onboarding-deadly and the
        // distinction matters for the next step.
        _error = e is ApiException
            ? 'Gagal memuat kode pairing: ${e.message}'
            : 'Gagal memuat kode pairing. Coba lagi.';
        _loading = false;
      });
    }
  }

  void _copyCode() {
    if (_code == null) return;
    Clipboard.setData(ClipboardData(text: _code!));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('Kode disalin!'),
          backgroundColor: ValerionTheme.sageGreen),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: _loading
                ? const CircularProgressIndicator(color: ValerionTheme.deepTeal)
                : _error != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline,
                              size: 64, color: ValerionTheme.coralRed),
                          const SizedBox(height: 16),
                          Text(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 18, color: ValerionTheme.darkText)),
                          const SizedBox(height: 24),
                          PrimaryGradientButton(
                              label: 'COBA LAGI',
                              radius: 16,
                              height: 64,
                              onPressed: _loadCode),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.family_restroom,
                              size: 72, color: ValerionTheme.deepTeal),
                          const SizedBox(height: 24),
                          const Text(
                            'Kode Pairing Anda',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color: ValerionTheme.darkText),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Berikan kode ini kepada Guardian Anda untuk menghubungkan akun.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 16, color: ValerionTheme.mutedText),
                          ),
                          const SizedBox(height: 32),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 32),
                            decoration: BoxDecoration(
                              color: ValerionTheme.white,
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: ValerionTheme.neumorphicShadow,
                            ),
                            child: Text(
                              _code ?? '------',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 48,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 8,
                                color: ValerionTheme.deepTeal,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          TactileTap(
                            onTap: _copyCode,
                            borderRadius: BorderRadius.circular(16),
                            child: Ink(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 12),
                              decoration: BoxDecoration(
                                color: ValerionTheme.deepTeal
                                    .withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.copy,
                                      size: 20, color: ValerionTheme.deepTeal),
                                  SizedBox(width: 8),
                                  Text('Salin Kode',
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: ValerionTheme.deepTeal)),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 40),
                          PrimaryGradientButton(
                            label: 'SAYA SUDAH MEMBERIKAN KODE',
                            radius: 16,
                            height: 72,
                            onPressed: widget.onContinue,
                          ),
                        ],
                      ),
          ),
        ),
      ),
    );
  }
}
