package service

import (
	"testing"
	"time"

	"github.com/angelique/valerion-backend/internal/model"
)

// Fixed clock: 2026-11-15 10:05 local. All cases are relative to it, so the
// test never depends on the wall clock.
var deriveNow = time.Date(2026, 11, 15, 10, 5, 0, 0, time.Local)

func hhmm(t time.Time) string { return t.Format("15:04") }

func sched(id, name string, createdAt time.Time, times ...string) model.MedicationSchedule {
	return model.MedicationSchedule{
		ID: id, HeartWarriorID: "hw-1", MedicationName: name, Times: times, CreatedAt: createdAt,
	}
}

func rec(scheduleID, status string, scheduledFor, recordedAt time.Time) model.AdherenceRecord {
	return model.AdherenceRecord{
		MedicationScheduleID: scheduleID, Status: status, ScheduledFor: scheduledFor, RecordedAt: recordedAt,
	}
}

func TestDeriveDoseStatuses(t *testing.T) {
	now := deriveNow
	longAgo := now.AddDate(0, -1, 0)
	dayStart := startOfDay(now)
	dayEnd := dayStart.AddDate(0, 0, 1).Add(-time.Second)

	slot3hAgo := now.Add(-3 * time.Hour).Truncate(time.Minute) // 07:05
	slot1hAgo := now.Add(-1 * time.Hour).Truncate(time.Minute) // 09:05

	type want struct {
		name   string
		slot   time.Time
		status string
	}
	cases := []struct {
		name      string
		from, to  time.Time
		schedules []model.MedicationSchedule
		records   []model.AdherenceRecord
		want      []want
	}{
		{
			name: "slot 3h ago, no record -> missed",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, hhmm(slot3hAgo))},
			want:      []want{{"Aspirin", slot3hAgo, model.AdherenceMissed}},
		},
		{
			name: "slot 1h ago, no record -> pending (inside grace)",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, hhmm(slot1hAgo))},
			want:      []want{{"Aspirin", slot1hAgo, AdherencePending}},
		},
		{
			name: "slot 3h ago, late record -> late (record beats missed)",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, hhmm(slot3hAgo))},
			records:   []model.AdherenceRecord{rec("s1", model.AdherenceLate, slot3hAgo, now.Add(-time.Hour))},
			want:      []want{{"Aspirin", slot3hAgo, model.AdherenceLate}},
		},
		{
			name: "slot 1h ago, on_time record -> on_time",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, hhmm(slot1hAgo))},
			records:   []model.AdherenceRecord{rec("s1", model.AdherenceOnTime, slot1hAgo, slot1hAgo.Add(5*time.Minute))},
			want:      []want{{"Aspirin", slot1hAgo, model.AdherenceOnTime}},
		},
		{
			name: "two records for one slot -> newest recorded_at wins, regardless of input order",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, hhmm(slot3hAgo))},
			records: []model.AdherenceRecord{
				rec("s1", model.AdherenceLate, slot3hAgo, now.Add(-30*time.Minute)),
				rec("s1", model.AdherenceOnTime, slot3hAgo, slot3hAgo.Add(time.Minute)),
			},
			want: []want{{"Aspirin", slot3hAgo, model.AdherenceLate}},
		},
		{
			name: "slot tomorrow -> pending",
			from: dayStart.AddDate(0, 0, 1), to: dayEnd.AddDate(0, 0, 1),
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, "08:00")},
			want:      []want{{"Aspirin", dayStart.AddDate(0, 0, 1).Add(8 * time.Hour), AdherencePending}},
		},
		{
			name: "schedule created after the slot -> slot not produced",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", now.Add(-time.Hour), hhmm(slot3hAgo))},
			want:      nil,
		},
		{
			name: "two medications sharing one slot -> two separate rows",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{
				sched("s1", "Aspirin", longAgo, hhmm(slot3hAgo)),
				sched("s2", "Bisoprolol", longAgo, hhmm(slot3hAgo)),
			},
			records: []model.AdherenceRecord{rec("s2", model.AdherenceOnTime, slot3hAgo, slot3hAgo)},
			want: []want{
				{"Aspirin", slot3hAgo, model.AdherenceMissed},
				{"Bisoprolol", slot3hAgo, model.AdherenceOnTime},
			},
		},
		{
			name: "record 45s off the slot still matches (rounding tolerance)",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, hhmm(slot3hAgo))},
			records: []model.AdherenceRecord{
				rec("s1", model.AdherenceOnTime, slot3hAgo.Add(45*time.Second), slot3hAgo.Add(time.Minute)),
			},
			want: []want{{"Aspirin", slot3hAgo, model.AdherenceOnTime}},
		},
		{
			name: "confirmation matching no current slot is kept, not dropped",
			from: dayStart, to: dayEnd,
			// Times were edited to a future slot after the 06:00 dose was confirmed.
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, "23:00")},
			records: []model.AdherenceRecord{
				rec("s1", model.AdherenceOnTime, dayStart.Add(6*time.Hour), dayStart.Add(6*time.Hour)),
			},
			want: []want{
				{"Aspirin", dayStart.Add(6 * time.Hour), model.AdherenceOnTime},
				{"Aspirin", dayStart.Add(23 * time.Hour), AdherencePending},
			},
		},
		{
			name: "multi-day window: one row per day per slot",
			from: dayStart.AddDate(0, 0, -2), to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, "06:00")},
			want: []want{
				{"Aspirin", dayStart.AddDate(0, 0, -2).Add(6 * time.Hour), model.AdherenceMissed},
				{"Aspirin", dayStart.AddDate(0, 0, -1).Add(6 * time.Hour), model.AdherenceMissed},
				{"Aspirin", dayStart.Add(6 * time.Hour), model.AdherenceMissed},
			},
		},
		{
			name: "malformed slot is skipped, valid one still derived",
			from: dayStart, to: dayEnd,
			schedules: []model.MedicationSchedule{sched("s1", "Aspirin", longAgo, "pagi", hhmm(slot3hAgo))},
			want:      []want{{"Aspirin", slot3hAgo, model.AdherenceMissed}},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := DeriveDoseStatuses(tc.from, tc.to, now, tc.schedules, tc.records, missedGrace)
			if len(got) != len(tc.want) {
				t.Fatalf("got %d doses, want %d: %+v", len(got), len(tc.want), got)
			}
			for i, w := range tc.want {
				g := got[i]
				if g.MedicationName != w.name || !g.SlotAt.Equal(w.slot) || g.Status != w.status {
					t.Errorf("dose[%d] = %s @ %s %q, want %s @ %s %q",
						i, g.MedicationName, g.SlotAt.Format(time.RFC3339), g.Status,
						w.name, w.slot.Format(time.RFC3339), w.status)
				}
				if g.HeartWarriorID != "hw-1" {
					t.Errorf("dose[%d] lost its HeartWarriorID: %q", i, g.HeartWarriorID)
				}
			}
		})
	}
}

// The grace boundary is the one place an off-by-one would silently flip a
// dose between "pending" and "missed" (K-02 definition of done: 08:00 slot
// is pending at 09:30 and missed at 10:05).
func TestDeriveDoseStatuses_GraceBoundary(t *testing.T) {
	day := time.Date(2026, 11, 15, 0, 0, 0, 0, time.Local)
	slot := day.Add(8 * time.Hour)
	schedules := []model.MedicationSchedule{sched("s1", "Aspirin", day.AddDate(0, -1, 0), "08:00")}

	cases := []struct {
		name string
		now  time.Time
		want string
	}{
		{"09:30 -> pending", day.Add(9*time.Hour + 30*time.Minute), AdherencePending},
		{"09:59:59 -> pending", slot.Add(missedGrace - time.Second), AdherencePending},
		{"10:00:00 exactly -> missed", slot.Add(missedGrace), model.AdherenceMissed},
		{"10:05 -> missed", day.Add(10*time.Hour + 5*time.Minute), model.AdherenceMissed},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := DeriveDoseStatuses(day, day.AddDate(0, 0, 1).Add(-time.Second), tc.now, schedules, nil, missedGrace)
			if len(got) != 1 || got[0].Status != tc.want {
				t.Fatalf("got %+v, want one dose with status %q", got, tc.want)
			}
		})
	}
}
