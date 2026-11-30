package service

import (
	"context"
	"errors"
	"fmt"
	"log"
	"sort"
	"strings"
	"time"
	"unicode/utf8"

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
	// Optional: wakes the HW device after a Guardian edit so its local
	// reminder alarms re-sync without the HW opening the app. Nil in tests
	// and dev; a schedule write never depends on it.
	syncPush alertDispatcher
}

func NewMedicationService(pool *pgxpool.Pool, encryptionKey string) *MedicationService {
	return &MedicationService{pool: pool, encryptionKey: encryptionKey}
}

// SetSchedulePush enables the "schedule changed" data push to the HW.
func (s *MedicationService) SetSchedulePush(d alertDispatcher) { s.syncPush = d }

// medicationScheduleChangedType is the FCM data type the HW app re-syncs on.
const medicationScheduleChangedType = "medication_schedule_changed"

// pushScheduleChanged tells the HW owning heartWarriorID (a profile id) to
// re-fetch its schedule. Fire-and-forget with its own 10 s budget, like the
// pairing push (S-3): the Guardian's write already succeeded and must not
// wait on, or fail because of, FCM.
func (s *MedicationService) pushScheduleChanged(heartWarriorID string) {
	if s.syncPush == nil || heartWarriorID == "" {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		var hwUserID string
		if err := s.pool.QueryRow(ctx,
			`SELECT user_id::text FROM heart_warrior_profiles WHERE id = $1`, heartWarriorID,
		).Scan(&hwUserID); err != nil {
			log.Printf("[medication] schedule push: resolve HW failed: %v", err)
			return
		}
		notifyGuardiansBestEffort(ctx, s.syncPush, []string{hwUserID}, heartWarriorID, "", "",
			map[string]string{"type": medicationScheduleChangedType}, "data", medicationScheduleChangedType)
	}()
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
		times, meal_timing, COALESCE(fall_risk_level, 'none'), created_at,
		pgp_sym_decrypt(drug_class, %s) AS drug_class`, keyParam, keyParam, keyParam)
}

func scanMedSchedule(row pgx.Row) (*model.MedicationSchedule, error) {
	var m model.MedicationSchedule
	// pgp_sym_decrypt is strict: NULL ciphertext decrypts to NULL, so an
	// unset drug_class scans into *string without a CASE guard.
	var drugClass *string
	err := row.Scan(&m.ID, &m.HeartWarriorID, &m.MedicationName, &m.Dose, &m.Times, &m.MealTiming, &m.FallRiskLevel, &m.CreatedAt, &drugClass)
	if err != nil {
		return nil, err
	}
	m.DrugClass = drugClass
	return &m, nil
}

const maxDrugClassRunes = 60

// ErrDrugClassTooLong is returned when "golongan" exceeds 60 runes. The column
// is BYTEA (encrypted), so SQL cannot enforce a character limit.
var ErrDrugClassTooLong = errors.New("golongan obat maksimal 60 karakter")

// normalizeDrugClass trims the free-text value and treats blank as "not set".
// It returns nil for an omitted/blank field so the stored column stays NULL
// instead of holding an encryption of an empty string.
func normalizeDrugClass(s *string) (*string, error) {
	if s == nil {
		return nil, nil
	}
	v := strings.TrimSpace(*s)
	if utf8.RuneCountInString(v) > maxDrugClassRunes {
		return nil, ErrDrugClassTooLong
	}
	if v == "" {
		return nil, nil
	}
	return &v, nil
}

// CreateSchedule adds a medication schedule for one of the Guardian's linked
// HWs. heartWarriorID must be one of this Guardian's own linked HWs (a
// Guardian may have up to MaxHeartWarriorsPerGuardian of them) — ownership is
// checked before the schedule is created.
func (s *MedicationService) CreateSchedule(ctx context.Context, guardianUserID, heartWarriorID string, req *model.CreateMedicationScheduleRequest) (*model.MedicationSchedule, error) {
	if heartWarriorID == "" {
		return nil, errors.New("heart_warrior_id wajib diisi")
	}
	if err := validateDoseTimes(req.Times); err != nil {
		return nil, err
	}
	drugClass, err := normalizeDrugClass(req.DrugClass)
	if err != nil {
		return nil, err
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
		INSERT INTO medication_schedules
			(heart_warrior_id, medication_name, dose, times, meal_timing, fall_risk_level, drug_class)
		VALUES ($1, pgp_sym_encrypt($2, $7), pgp_sym_encrypt($3, $7), $4, $5, $6,
		        pgp_sym_encrypt(NULLIF($8, ''), $7))
		RETURNING `+medScheduleColumns("$7"),
		hwID, req.MedicationName, req.Dose, req.Times, req.MealTiming, fallRisk,
		s.encryptionKey, drugClass))
	if err != nil {
		return nil, fmt.Errorf("insert medication schedule: %w", err)
	}
	s.pushScheduleChanged(hwID)
	return m, nil
}

// ErrMedicationScheduleNotFound covers both "no such schedule" and "exists but
// belongs to another Guardian's HW" — deliberately indistinguishable, so a
// Guardian cannot probe which schedule IDs exist. Handlers map it to 404.
var ErrMedicationScheduleNotFound = errors.New("jadwal obat tidak ditemukan")

// ErrInvalidDoseTime is returned when a dose time is not a 24h "HH:MM" slot.
var ErrInvalidDoseTime = errors.New("jam minum obat harus berformat HH:MM (00:00-23:59)")

// validateDoseTimes rejects any slot that is not strict zero-padded 24h
// "HH:MM". Without this a malformed slot is stored and then silently skipped
// by parseSlot, so the late-dose logic would reason over fewer doses than
// the patient actually has.
func validateDoseTimes(times []string) error {
	for _, t := range times {
		if len(t) != 5 {
			return ErrInvalidDoseTime
		}
		if _, err := time.Parse("15:04", t); err != nil {
			return ErrInvalidDoseTime
		}
	}
	return nil
}

// guardianOwnsScheduleClause scopes a write on medication_schedules to
// schedules of HWs linked to the calling Guardian. Ownership lives in the
// same statement as the write (not a separate check-then-act query), so an
// unlink between check and write cannot slip a write through.
// guardianParam is the positional placeholder holding the Guardian's users.id.
func guardianOwnsScheduleClause(guardianParam string) string {
	return `heart_warrior_id IN (SELECT id FROM heart_warrior_profiles WHERE guardian_id = ` + guardianParam + `)`
}

// UpdateSchedule replaces the editable fields of one schedule belonging to a
// HW linked to the calling Guardian. Full replace, same payload as create;
// an omitted fall_risk_level keeps the stored value (legacy behaviour), while
// an omitted drug_class clears it — the current Guardian form always sends the
// field, so "not sent" means the Guardian emptied it.
// Adherence history stays attached to the schedule row.
func (s *MedicationService) UpdateSchedule(ctx context.Context, guardianUserID, scheduleID string, req *model.CreateMedicationScheduleRequest) (*model.MedicationSchedule, error) {
	if err := validateDoseTimes(req.Times); err != nil {
		return nil, err
	}
	drugClass, err := normalizeDrugClass(req.DrugClass)
	if err != nil {
		return nil, err
	}

	m, err := scanMedSchedule(s.pool.QueryRow(ctx, `
		UPDATE medication_schedules
		SET medication_name = pgp_sym_encrypt($1, $7),
		    dose            = pgp_sym_encrypt($2, $7),
		    times           = $3,
		    meal_timing     = $4,
		    fall_risk_level = COALESCE(NULLIF($5, ''), fall_risk_level),
		    drug_class      = pgp_sym_encrypt(NULLIF($9, ''), $7)
		WHERE id = $6 AND `+guardianOwnsScheduleClause("$8")+`
		RETURNING `+medScheduleColumns("$7"),
		req.MedicationName, req.Dose, req.Times, req.MealTiming, req.FallRiskLevel,
		scheduleID, s.encryptionKey, guardianUserID, drugClass))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrMedicationScheduleNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("update medication schedule: %w", err)
	}
	s.pushScheduleChanged(m.HeartWarriorID)
	return m, nil
}

// DeleteSchedule removes one schedule belonging to a HW linked to the calling
// Guardian. medication_adherence_records rows cascade with it (schema
// ON DELETE CASCADE), i.e. the adherence history of that medication is
// deleted too — the Guardian UI warns about this before confirming.
func (s *MedicationService) DeleteSchedule(ctx context.Context, guardianUserID, scheduleID string) error {
	var hwID string
	err := s.pool.QueryRow(ctx,
		`DELETE FROM medication_schedules WHERE id = $1 AND `+guardianOwnsScheduleClause("$2")+`
		 RETURNING heart_warrior_id::text`,
		scheduleID, guardianUserID).Scan(&hwID)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrMedicationScheduleNotFound
	}
	if err != nil {
		return fmt.Errorf("delete medication schedule: %w", err)
	}
	s.pushScheduleChanged(hwID)
	return nil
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

// GetTodayStatus implements FR-21's "status obat hari ini" card. Every slot of
// today is returned with its status derived at read time (decision D3): there
// is no scheduler and no stored "missed" row, so pending and missed are
// distinguished by the same helper the clinical report uses.
//
// Scoping matches GetSchedules: a Guardian must pass heart_warrior_id and be
// linked to it; a HW reads its own profile.
func (s *MedicationService) GetTodayStatus(ctx context.Context, userID, role, heartWarriorID string) (*model.TodayMedicationStatus, error) {
	return s.getTodayStatus(ctx, userID, role, heartWarriorID, time.Now())
}

// getTodayStatus carries the clock as a parameter so the day boundary and the
// grace window are testable without waiting for wall-clock time.
func (s *MedicationService) getTodayStatus(ctx context.Context, userID, role, heartWarriorID string, now time.Time) (*model.TodayMedicationStatus, error) {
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

	// Local wall-clock day; a "HH:MM" schedule has no meaning in UTC.
	from := startOfDay(now)
	to := from.AddDate(0, 0, 1).Add(-time.Second)

	schedules, records, err := loadAdherenceInputs(ctx, s.pool, s.encryptionKey, hwID, from)
	if err != nil {
		return nil, err
	}

	doseBySchedule := make(map[string]string, len(schedules))
	for _, sch := range schedules {
		doseBySchedule[sch.ID] = sch.Dose
	}

	st := &model.TodayMedicationStatus{
		Date:  from.Format("2006-01-02"),
		Slots: []model.TodayDose{},
		Summary: map[string]int{
			"taken": 0, "late": 0, "missed": 0, "pending": 0, "total": 0,
		},
	}
	for _, d := range DeriveDoseStatuses(from, to, now, schedules, records, missedGrace) {
		st.Slots = append(st.Slots, model.TodayDose{
			ScheduleID:     d.ScheduleID,
			MedicationName: d.MedicationName,
			Dose:           doseBySchedule[d.ScheduleID],
			SlotAt:         d.SlotAt,
			Status:         d.Status,
		})
		st.Summary["total"]++
		switch d.Status {
		case model.AdherenceOnTime, model.AdherenceLate:
			st.Summary["taken"]++
			if d.Status == model.AdherenceLate {
				st.Summary["late"]++
			}
		case model.AdherenceMissed:
			st.Summary["missed"]++
		default: // AdherencePending
			st.Summary["pending"]++
		}
	}
	return st, nil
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
//
// PERIOD SEMANTICS (item 6, audit M-8): "month" means a ROLLING 30-DAY window
// ending today — NOT the calendar month. This is deliberate (no month-boundary
// logic to maintain, the grid answers "the last 30 days" which is what a
// doctor wants at a kontrol visit) and must be described as such in the
// thesis text — see docs/revisi-naskah-ta.md §Dokumentasi periode Laporan
// Klinis. The Flutter filter label "Bulan" maps to this rolling window.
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

	// Statuses are derived at read time (FR-11, decision D3) by the same
	// function the Guardian timeline uses, so both views always agree. The
	// window runs to the END of today: today's not-yet-due slots come back as
	// "pending" instead of being absent (an empty cell reads as "missed").
	from := startOfDay(start)
	to := startOfDay(end).AddDate(0, 0, 1).Add(-time.Second)
	schedules, records, err := loadAdherenceInputs(ctx, s.pool, s.encryptionKey, hwID, from)
	if err != nil {
		return nil, err
	}
	fillAdherenceReportRows(report, DeriveDoseStatuses(from, to, end, schedules, records, missedGrace))
	return report, nil
}

// reportStatusSeverity ranks statuses for collapsing several doses into the
// single (day, medication) cell of the report grid: the worst one wins, so a
// missed morning dose is never hidden behind an on-time evening dose.
var reportStatusSeverity = map[string]int{
	model.AdherenceOnTime: 1,
	AdherencePending:      2,
	model.AdherenceLate:   3,
	model.AdherenceMissed: 4,
}

// fillAdherenceReportRows writes one status per (day, medication name) into
// report.Rows. A medication with several doses a day (or two schedules under
// the same name) collapses to its worst status of that day.
func fillAdherenceReportRows(report *model.AdherenceReport, doses []DerivedDose) {
	for _, d := range doses {
		day := d.SlotAt.Format("2006-01-02")
		if report.Rows[day] == nil {
			report.Rows[day] = map[string]string{}
		}
		if cur, ok := report.Rows[day][d.MedicationName]; !ok ||
			reportStatusSeverity[d.Status] > reportStatusSeverity[cur] {
			report.Rows[day][d.MedicationName] = d.Status
		}
	}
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
