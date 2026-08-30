/// The deterministic Vale Voice router response from POST /voice/process.
///
/// The backend LLM produces only [intent]; [action], [message] and [showSOS]
/// are filled by the Go intent router from static templates. The client must
/// never treat [message] as model-generated free text — it is always one of a
/// fixed set of template sentences (AGENTS.md <vale-voice-scope>).
class VoiceCommandResponse {
  final String intent; // DARURAT | OBAT | BANTUAN | TIDAK_DIKENAL | GEJALA | error
  final String action;
  final String message;
  final bool showSOS;

  const VoiceCommandResponse({
    required this.intent,
    required this.action,
    required this.message,
    required this.showSOS,
  });

  bool get isDARURAT => intent == 'DARURAT';
  bool get isOBAT => intent == 'OBAT';
  bool get isBANTUAN => intent == 'BANTUAN';
  bool get isGEJALA => intent == 'GEJALA';
  bool get isTIDAK_DIKENAL => intent == 'TIDAK_DIKENAL';

  factory VoiceCommandResponse.fromJson(Map<String, dynamic> json) {
    return VoiceCommandResponse(
      intent: json['intent'] ?? 'TIDAK_DIKENAL',
      action: json['action'] ?? 'none',
      message: json['message'] ?? '',
      showSOS: json['show_sos'] == true,
    );
  }
}
