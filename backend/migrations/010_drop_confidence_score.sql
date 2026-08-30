-- ============================================================
-- Valerion Database Schema - Migration 010
-- Drops voice_command_logs.confidence_score. LLM confidence scores are
-- not calibrated probabilities and are not used anywhere in the routing
-- logic (see AGENTS.md <llm-config>). The column was marked dead on
-- creation in migration 001 and is removed here.
--
-- Do NOT run this migration until reviewed — ask the user to run it.
-- ============================================================

ALTER TABLE voice_command_logs
  DROP COLUMN IF EXISTS confidence_score;
