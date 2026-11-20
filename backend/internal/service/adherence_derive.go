package service

import (
	"context"
	"fmt"
	"sort"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// missedGrace is how long after a dose slot has passed, with no confirmation,
// before the dose counts as "terlewat" (FR-11, decision D3). Product default,
// not a research variable — same class as PairingCodeTTL: may be changed, but
// record the change. 2 hours so that forgetting for 30-60 minutes does not
// immediately read as a missed dose.
const missedGrace = 2 * time.Hour

// AdherencePending is a DISPLAY-ONLY status: the slot's grace window has not
// elapsed and nothing was confirmed yet. It is never written to the database
// (the DB enum stays on_time/late/missed) — see decision D3.
const AdherencePending = "pending"

// slotMatchTolerance absorbs second/minute rounding when a client sends an
// explicit scheduled_for. Deliberately NOT as wide as onTimeWindow: that
// would merge two neighbouring slots into one.
const slotMatchTolerance = 60 * time.Second

// DerivedDose is the adherence status of one dose slot, computed at read time.
type DerivedDose struct {
	ScheduleID     string
	HeartWarriorID string
	MedicationName string
	SlotAt         time.Time
	Status         string // model.AdherenceOnTime | AdherenceLate | AdherenceMissed | AdherencePending
	// RecordedAt is when the dose was confirmed; zero when Status came from
	// rule 2 or 3 (no confirmation exists).
	RecordedAt time.Time
}

// DeriveDoseStatuses returns one status per dose slot in [from, to].
//
// There is no scheduler writing "missed" rows (decision D3): the table only
// holds explicit confirmations, and "missed" is derived here on every read.
//
// Rules, in evaluation order:
//  1. a confirmation record exists for (schedule, slot) -> the record's
//     status; with several records for one slot the newest recorded_at wins
//     (the table has no unique constraint, a slot can be confirmed twice)
//  2. slot + grace is still in the future               -> AdherencePending
//  3. otherwise                                         -> model.AdherenceMissed
//
// Slots before the schedule's CreatedAt are not produced, so a medication
// registered today does not show weeks of "missed" doses.
//
// A confirmation that matches no current slot (the schedule's times were
// edited after the dose was confirmed) is still returned, at its own
// scheduled_for: a dose the patient confirmed must never disappear from the
// Guardian's view.
//
// Slots are built in now's location; pass a local `now` (never UTC), because
// "HH:MM" dose times are wall-clock times.
//
// Pure function, no I/O. Complexity: O(D*S*T + R) time for D days, S
// schedules, T slots per schedule, R records; O(D*S*T + R) space.
func DeriveDoseStatuses(
	from, to, now time.Time,
	schedules []model.MedicationSchedule,
	records []model.AdherenceRecord,
	grace time.Duration,
) []DerivedDose {
	loc := now.Location()
	from, to = from.In(loc), to.In(loc)

	bySchedule := make(map[string][]model.AdherenceRecord, len(schedules))
	for _, r := range records {
		bySchedule[r.MedicationScheduleID] = append(bySchedule[r.MedicationScheduleID], r)
	}

	doses := []DerivedDose{}
	for _, s := range schedules {
		recs := bySchedule[s.ID]
		used := make([]bool, len(recs))

		for day := startOfDay(from); !day.After(to); day = day.AddDate(0, 0, 1) {
			for _, hhmm := range s.Times {
				slot, ok := parseSlot(hhmm, day)
				if !ok || slot.Before(from) || slot.After(to) || slot.Before(s.CreatedAt) {
					continue
				}
				d := DerivedDose{
					ScheduleID:     s.ID,
					HeartWarriorID: s.HeartWarriorID,
					MedicationName: s.MedicationName,
					SlotAt:         slot,
				}

				best := -1
				for i, r := range recs {
					if absDuration(r.ScheduledFor.Sub(slot)) > slotMatchTolerance {
						continue
					}
					used[i] = true
					if best == -1 || r.RecordedAt.After(recs[best].RecordedAt) {
						best = i
					}
				}

				switch {
				case best >= 0:
					d.Status = recs[best].Status
					d.RecordedAt = recs[best].RecordedAt
				case slot.Add(grace).After(now):
					d.Status = AdherencePending
				default:
					d.Status = model.AdherenceMissed
				}
				doses = append(doses, d)
			}
		}

		// Confirmations that match no current slot: keep the newest one per
		// (schedule, minute) so a double-tap does not show twice.
		orphans := map[time.Time]model.AdherenceRecord{}
		for i, r := range recs {
			if used[i] || r.ScheduledFor.Before(from) || r.ScheduledFor.After(to) {
				continue
			}
			k := r.ScheduledFor.Round(time.Minute)
			if cur, ok := orphans[k]; !ok || r.RecordedAt.After(cur.RecordedAt) {
				orphans[k] = r
			}
		}
		for _, r := range orphans {
			doses = append(doses, DerivedDose{
				ScheduleID:     s.ID,
				HeartWarriorID: s.HeartWarriorID,
				MedicationName: s.MedicationName,
				SlotAt:         r.ScheduledFor.In(loc),
				Status:         r.Status,
				RecordedAt:     r.RecordedAt,
			})
		}
	}

	// Deterministic output order (map iteration above is not).
	sort.Slice(doses, func(i, j int) bool {
		if !doses[i].SlotAt.Equal(doses[j].SlotAt) {
			return doses[i].SlotAt.Before(doses[j].SlotAt)
		}
		if doses[i].MedicationName != doses[j].MedicationName {
			return doses[i].MedicationName < doses[j].MedicationName
		}
		return doses[i].ScheduleID < doses[j].ScheduleID
	})
	return doses
}

func startOfDay(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, t.Location())
}

// loadAdherenceInputs reads the two inputs DeriveDoseStatuses needs for ONE
// Heart Warrior: every schedule, and the confirmations whose slot is at or
// after `from`.
//
// The caller MUST have authorised hwProfileID for the requesting user first
// (own profile for a HW, isHeartWarriorLinkedToGuardian for a Guardian) —
// this function only scopes by heart_warrior_id.
//
// medication_name is pgcrypto bytea (migration 014) and is decrypted here.
func loadAdherenceInputs(ctx context.Context, pool *pgxpool.Pool, encryptionKey, hwProfileID string, from time.Time) ([]model.MedicationSchedule, []model.AdherenceRecord, error) {
	schedRows, err := pool.Query(ctx, `
		SELECT id, heart_warrior_id, pgp_sym_decrypt(medication_name, $2),
		       pgp_sym_decrypt(dose, $2), times, created_at
		FROM medication_schedules
		WHERE heart_warrior_id = $1`, hwProfileID, encryptionKey)
	if err != nil {
		return nil, nil, fmt.Errorf("query adherence schedules: %w", err)
	}
	defer schedRows.Close()

	schedules := []model.MedicationSchedule{}
	for schedRows.Next() {
		var s model.MedicationSchedule
		if err := schedRows.Scan(&s.ID, &s.HeartWarriorID, &s.MedicationName, &s.Dose, &s.Times, &s.CreatedAt); err != nil {
			return nil, nil, fmt.Errorf("scan adherence schedule: %w", err)
		}
		schedules = append(schedules, s)
	}
	if err := schedRows.Err(); err != nil {
		return nil, nil, fmt.Errorf("read adherence schedules: %w", err)
	}

	recRows, err := pool.Query(ctx, `
		SELECT mar.id, mar.medication_schedule_id, mar.status, mar.scheduled_for, mar.recorded_at
		FROM medication_adherence_records mar
		JOIN medication_schedules ms ON ms.id = mar.medication_schedule_id
		WHERE ms.heart_warrior_id = $1 AND mar.scheduled_for >= $2`,
		hwProfileID, from.Add(-slotMatchTolerance))
	if err != nil {
		return nil, nil, fmt.Errorf("query adherence records: %w", err)
	}
	defer recRows.Close()

	records := []model.AdherenceRecord{}
	for recRows.Next() {
		var r model.AdherenceRecord
		if err := recRows.Scan(&r.ID, &r.MedicationScheduleID, &r.Status, &r.ScheduledFor, &r.RecordedAt); err != nil {
			return nil, nil, fmt.Errorf("scan adherence record: %w", err)
		}
		records = append(records, r)
	}
	if err := recRows.Err(); err != nil {
		return nil, nil, fmt.Errorf("read adherence records: %w", err)
	}
	return schedules, records, nil
}
