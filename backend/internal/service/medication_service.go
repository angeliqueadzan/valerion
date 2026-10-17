package service

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// MedicationService is the MedAlert module. Fully deterministic, zero AI
// (AGENTS.md <medalert>). All schedules are Guardian-created; the HW only
// confirms doses.
type MedicationService struct {
	pool          *pgxpool.Pool
	encryptionKey string
}

func NewMedicationService(pool *pgxpool.Pool, encryptionKey string) *MedicationService {
	return &MedicationService{pool: pool, encryptionKey: encryptionKey}
}

const onTimeWindow = 30 * time.Minute

// medScheduleColumns builds the SELECT/RETURNING column list with
// medication_name/dose decrypted via pgcrypto (NFR-05, migration 014).
// keyParam is the positional placeholder (e.g. "$2") the caller must also
// pass as a query argument.
func medScheduleColumns(keyParam string) string {
	return fmt.Sprintf(`id, heart_warrior_id,
		pgp_sym_decrypt(medication_name, %s) AS medication_name,
		pgp_sym_decrypt(dose, %s) AS dose,
		times, meal_timing, COALESCE(fall_risk_level, 'none'), created_at`, keyParam, keyParam)
}

func scanMedSchedule(row pgx.Row) (*model.MedicationSchedule, error) {
	var m model.MedicationSchedule
	err := row.Scan(&m.ID, &m.HeartWarriorID, &m.MedicationName, &m.Dose, &m.Times, &m.MealTiming, &m.FallRiskLevel, &m.CreatedAt)
	if err != nil {
		return nil, err
	}
	return &m, nil
}

// CreateSchedule adds a medication schedule for one of the Guardian's linked
// HWs. heartWarriorID must be one of this Guardian's own linked HWs (a
// Guardian may have up to MaxHeartWarriorsPerGuardian of them) — ownership is
// checked before the schedule is created.
func (s *MedicationService) CreateSchedule(ctx context.Context, guardianUserID, heartWarriorID string, req *model.CreateMedicationScheduleRequest) (*model.MedicationSchedule, error) {
	if heartWarriorID == "" {
		return nil, errors.New("heart_warrior_id wajib diisi")
	}
	linked, err := isHeartWarriorLinkedToGuardian(ctx, s.pool, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}
	if !linked {
		return nil, ErrNotLinkedToGuardian
	}
	hwID := heartWarriorID

	fallRisk := req.FallRiskLevel
	if fallRisk == "" {
		fallRisk = "none"
	}

	m, err := scanMedSchedule(s.pool.QueryRow(ctx, `
		INSERT INTO medication_schedules (heart_warrior_id, medication_name, dose, times, meal_timing, fall_risk_level)
		VALUES ($1, pgp_sym_encrypt($2, $7), pgp_sym_encrypt($3, $7), $4, $5, $6)
		RETURNING `+medScheduleColumns("$7"),
		hwID, req.MedicationName, req.Dose, req.Times, req.MealTiming, fallRisk, s.encryptionKey))
	if err != nil {
		return nil, fmt.Errorf("insert medication schedule: %w", err)
	}
	return m, nil
}

// GetSchedules lists schedules for the caller's own HW (HW role), or for one
// HW linked to the calling Guardian (Guardian role — heartWarriorID is
// required and ownership is checked).
func (s *MedicationService) GetSchedules(ctx context.Context, userID, role, heartWarriorID string) ([]model.MedicationSchedule, error) {
	var hwID string
	var err error
	if role == model.RoleGuardian {
		if heartWarriorID == "" {
			return nil, errors.New("heart_warrior_id wajib diisi")
		}
		var linked bool
		linked, err = isHeartWarriorLinkedToGuardian(ctx, s.pool, userID, heartWarriorID)
		if err != nil {
			return nil, err
		}
		if !linked {
			return nil, ErrNotLinkedToGuardian
		}
		hwID = heartWarriorID
	} else {
		hwID, err = heartWarriorProfileIDForUser(ctx, s.pool, userID)
	}
	if err != nil {
		return nil, err
	}

	rows, err := s.pool.Query(ctx,
		`SELECT `+medScheduleColumns("$2")+` FROM medication_schedules WHERE heart_warrior_id = $1 ORDER BY created_at`, hwID, s.encryptionKey)
	if err != nil {
		return nil, fmt.Errorf("query medication schedules: %w", err)
	}
	defer rows.Close()

	schedules := []model.MedicationSchedule{}
	for rows.Next() {
		m, err := scanMedSchedule(rows)
		if err != nil {
			return nil, err
		}
		schedules = append(schedules, *m)
	}
	return schedules, rows.Err()
}

// scheduleTimes returns the "HH:MM" slots of a schedule, ascending, and the
// heart_warrior_id that owns it.
func (s *MedicationService) scheduleTimes(ctx context.Context, scheduleID string) ([]string, string, error) {
	var times []string
	var hwID string
	err := s.pool.QueryRow(ctx,
		`SELECT times, heart_warrior_id FROM medication_schedules WHERE id = $1`, scheduleID,
	).Scan(&times, &hwID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", errors.New("medication schedule not found")
	}
	if err != nil {
		return nil, "", err
	}
	sort.Strings(times)
	return times, hwID, nil
}

// RecordAdherence records one confirmed dose as on_time or late, comparing now
// against the targeted slot (AGENTS.md <medalert>).
func (s *MedicationService) RecordAdherence(ctx context.Context, hwUserID, scheduleID string, req *model.RecordAdherenceRequest) (*model.AdherenceRecord, error) {
	// Ownership check: the schedule must belong to the calling HW.
	hwProfileID, err := heartWarriorProfileIDForUser(ctx, s.pool, hwUserID)
	if err != nil {
		return nil, err
	}
	times, ownerID, err := s.scheduleTimes(ctx, scheduleID)
	if err != nil {
		return nil, err
	}
	if ownerID != hwProfileID {
		return nil, errors.New("medication schedule does not belong to this heart warrior")
	}

	now := time.Now()
	scheduledFor := now
	if req.ScheduledFor != nil {
		scheduledFor = *req.ScheduledFor
	} else if slot, ok := nearestSlotToday(times, now); ok {
		scheduledFor = slot
	}

	status := model.AdherenceOnTime
	if diff := now.Sub(scheduledFor); diff < -onTimeWindow || diff > onTimeWindow {
		status = model.AdherenceLate
	}

	var rec model.AdherenceRecord
	err = s.pool.QueryRow(ctx, `
		INSERT INTO medication_adherence_records (medication_schedule_id, status, scheduled_for)
		VALUES ($1, $2, $3)
		RETURNING id, medication_schedule_id, status, scheduled_for, recorded_at`,
		scheduleID, status, scheduledFor,
	).Scan(&rec.ID, &rec.MedicationScheduleID, &rec.Status, &rec.ScheduledFor, &rec.RecordedAt)
	if err != nil {
		return nil, fmt.Errorf("insert adherence record: %w", err)
	}
	return &rec, nil
}

// GetAdherenceInstruction implements the late-dose guidance: if more than half
// the dosing interval remains before the next dose, take now; otherwise skip
// and do not double up (AGENTS.md <medalert> "Late dose logic").
//
// Ownership check: the caller's own HW (HW role), or the calling Guardian's
// linked HW (Guardian role) — same scoping as GetSchedules/GetReport. Without
// this, any authenticated caller could read another patient's dose
// instructions by guessing scheduleID.
func (s *MedicationService) GetAdherenceInstruction(ctx context.Context, userID, role, scheduleID string) (*model.AdherenceInstruction, error) {
	times, ownerHWID, err := s.scheduleTimes(ctx, scheduleID)
	if err != nil {
		return nil, err
	}

	if role == model.RoleGuardian {
		linked, err := isHeartWarriorLinkedToGuardian(ctx, s.pool, userID, ownerHWID)
		if err != nil {
			return nil, err
		}
		if !linked {
			return nil, ErrNotLinkedToGuardian
		}
	} else {
		hwProfileID, err := heartWarriorProfileIDForUser(ctx, s.pool, userID)
		if err != nil {
			return nil, err
		}
		if hwProfileID != ownerHWID {
			return nil, errors.New("medication schedule does not belong to this heart warrior")
		}
	}

	if len(times) == 0 {
		return nil, errors.New("schedule has no dose times")
	}

	now := time.Now()
	frequency := dosingFrequency(times)
	next, hasNext := nextSlotFromNow(times, now)

	instr := &model.AdherenceInstruction{}
	if hasNext {
		instr.NextDoseAt = next.Format("15:04")
		timeToNext := next.Sub(now)
		if timeToNext > frequency/2 {
			instr.Action = "take_now"
			instr.Message = "Masih ada cukup jarak ke dosis berikutnya. Minum dosis ini sekarang juga."
		} else {
			instr.Action = "skip"
			instr.Message = "Dosis berikutnya sudah dekat. Lewati dosis ini — JANGAN menggandakan dosis."
		}
	} else {
		// No dose left today: safe to take the missed one now.
		instr.Action = "take_now"
		instr.Message = "Tidak ada dosis lagi hari ini. Minum dosis ini sekarang juga."
	}
	return instr, nil
}

// GetReport builds the date x medication adherence grid for the caller's own
// HW (HW role), or for one HW linked to the calling Guardian (Guardian role —
// heartWarriorID is required and ownership is checked). period is "week"
// (default) or "month".
func (s *MedicationService) GetReport(ctx context.Context, userID, role, heartWarriorID, period string) (*model.AdherenceReport, error) {
	var hwID string
	var err error
	if role == model.RoleGuardian {
		if heartWarriorID == "" {
			return nil, errors.New("heart_warrior_id wajib diisi")
		}
		var linked bool
		linked, err = isHeartWarriorLinkedToGuardian(ctx, s.pool, userID, heartWarriorID)
		if err != nil {
			return nil, err
		}
		if !linked {
			return nil, ErrNotLinkedToGuardian
		}
		hwID = heartWarriorID
	} else {
		hwID, err = heartWarriorProfileIDForUser(ctx, s.pool, userID)
	}
	if err != nil {
		return nil, err
	}

	days := 7
	if period == "month" {
		days = 30
	}
	end := time.Now()
	start := end.AddDate(0, 0, -(days - 1))

	report := &model.AdherenceReport{
		From:        start.Format("2006-01-02"),
		To:          end.Format("2006-01-02"),
		Medications: []string{},
		Rows:        map[string]map[string]string{},
	}

	// Medication list. ORDER BY must sort the DECRYPTED value — sorting by
	// the raw encrypted bytes would give a meaningless order (NFR-05,
	// migration 014).
	medRows, err := s.pool.Query(ctx,
		`SELECT DISTINCT pgp_sym_decrypt(medication_name, $2) FROM medication_schedules
		 WHERE heart_warrior_id = $1 ORDER BY 1`, hwID, s.encryptionKey)
	if err != nil {
		return nil, fmt.Errorf("query report medications: %w", err)
	}
	defer medRows.Close()
	for medRows.Next() {
		var name string
		if err := medRows.Scan(&name); err != nil {
			return nil, err
		}
		report.Medications = append(report.Medications, name)
	}
	if err := medRows.Err(); err != nil {
		return nil, err
	}

	// One status per (day, medication): the latest record in the window.
	recRows, err := s.pool.Query(ctx, `
		SELECT to_char(mar.scheduled_for, 'YYYY-MM-DD') AS d,
		       pgp_sym_decrypt(ms.medication_name, $3) AS medication_name,
		       mar.status
		FROM medication_adherence_records mar
		JOIN medication_schedules ms ON ms.id = mar.medication_schedule_id
		WHERE ms.heart_warrior_id = $1 AND mar.scheduled_for >= $2
		ORDER BY mar.recorded_at`,
		hwID, start.AddDate(0, 0, 0), s.encryptionKey)
	if err != nil {
		return nil, fmt.Errorf("query report records: %w", err)
	}
	defer recRows.Close()
	for recRows.Next() {
		var day, name, status string
		if err := recRows.Scan(&day, &name, &status); err != nil {
			return nil, err
		}
		if report.Rows[day] == nil {
			report.Rows[day] = map[string]string{}
		}
		report.Rows[day][name] = status // later rows (newer recorded_at) win
	}
	return report, recRows.Err()
}

// --- slot math helpers -------------------------------------------------------

func parseSlot(hhmm string, ref time.Time) (time.Time, bool) {
	t, err := time.ParseInLocation("15:04", hhmm, ref.Location())
	if err != nil {
		return time.Time{}, false
	}
	return time.Date(ref.Year(), ref.Month(), ref.Day(), t.Hour(), t.Minute(), 0, 0, ref.Location()), true
}

func nearestSlotToday(times []string, now time.Time) (time.Time, bool) {
	best := time.Time{}
	found := false
	for _, hhmm := range times {
		slot, ok := parseSlot(hhmm, now)
		if !ok {
			continue
		}
		if !found || absDuration(now.Sub(slot)) < absDuration(now.Sub(best)) {
			best, found = slot, true
		}
	}
	return best, found
}

func nextSlotFromNow(times []string, now time.Time) (time.Time, bool) {
	for _, hhmm := range times {
		slot, ok := parseSlot(hhmm, now)
		if ok && slot.After(now) {
			return slot, true
		}
	}
	return time.Time{}, false
}

// dosingFrequency estimates the interval between consecutive doses. With a
// single daily dose it is 24h; otherwise the smallest gap between slots.
func dosingFrequency(times []string) time.Duration {
	if len(times) < 2 {
		return 24 * time.Hour
	}
	ref := time.Now()
	var slots []time.Time
	for _, hhmm := range times {
		if slot, ok := parseSlot(hhmm, ref); ok {
			slots = append(slots, slot)
		}
	}
	if len(slots) < 2 {
		return 24 * time.Hour
	}
	sort.Slice(slots, func(i, j int) bool { return slots[i].Before(slots[j]) })
	min := 24 * time.Hour
	for i := 1; i < len(slots); i++ {
		if gap := slots[i].Sub(slots[i-1]); gap > 0 && gap < min {
			min = gap
		}
	}
	return min
}

func absDuration(d time.Duration) time.Duration {
	if d < 0 {
		return -d
	}
	return d
}
