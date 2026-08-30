package model

// The five Vale Voice intent classes. This is the complete output space of the
// classifier — a finite set so Bab 4 can score it with a confusion matrix
// (AGENTS.md <vale-voice-scope>).
const (
	IntentDarurat      = "DARURAT"
	IntentObat         = "OBAT"
	IntentBantuan      = "BANTUAN"
	IntentTidakDikenal = "TIDAK_DIKENAL"
	IntentGejala       = "GEJALA"
)

type VoiceProcessRequest struct {
	Transcript         string `json:"transcript" binding:"required"`
	ConsecutiveUnknown int    `json:"consecutive_unknown"`
}

// VoiceCommandResponse is the deterministic intent-router output. The LLM
// contributes only Intent; Action, Message and ShowSOS are filled by the Go
// router from static templates — the LLM never generates user-facing text
// (AGENTS.md <vale-voice-scope>).
type VoiceCommandResponse struct {
	Intent  string `json:"intent"`
	Action  string `json:"action"`
	Message string `json:"message"`
	ShowSOS bool   `json:"show_sos"`
}
