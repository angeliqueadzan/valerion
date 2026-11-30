package model

import (
	"encoding/json"
	"testing"

	"github.com/gin-gonic/gin/binding"
)

func TestUpdateHWLocationRequestBatteryValidation(t *testing.T) {
	tests := []struct {
		name    string
		body    string
		wantErr bool
		wantNil bool
	}{
		{"omitted stays nil", `{"latitude":-6.9,"longitude":107.6}`, false, true},
		{"explicit null stays nil", `{"latitude":-6.9,"longitude":107.6,"battery_level":null}`, false, true},
		{"zero is a real value", `{"latitude":-6.9,"longitude":107.6,"battery_level":0}`, false, false},
		{"hundred ok", `{"latitude":-6.9,"longitude":107.6,"battery_level":100}`, false, false},
		{"above range rejected", `{"latitude":-6.9,"longitude":107.6,"battery_level":101}`, true, false},
		{"negative rejected", `{"latitude":-6.9,"longitude":107.6,"battery_level":-1}`, true, false},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var req UpdateHWLocationRequest
			if err := json.Unmarshal([]byte(tt.body), &req); err != nil {
				t.Fatalf("unmarshal: %v", err)
			}
			err := binding.Validator.ValidateStruct(&req)
			if (err != nil) != tt.wantErr {
				t.Fatalf("validate err = %v, wantErr %v", err, tt.wantErr)
			}
			if !tt.wantErr && (req.BatteryLevel == nil) != tt.wantNil {
				t.Fatalf("BatteryLevel nil = %v, want %v", req.BatteryLevel == nil, tt.wantNil)
			}
		})
	}
}

func TestUpdateHWBatteryRequestValidation(t *testing.T) {
	tests := []struct {
		name    string
		body    string
		wantErr bool
	}{
		{"valid", `{"battery_level":85}`, false},
		{"zero is a real reading", `{"battery_level":0}`, false},
		{"missing", `{}`, true},
		{"above 100", `{"battery_level":101}`, true},
		{"negative", `{"battery_level":-1}`, true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var req UpdateHWBatteryRequest
			if err := json.Unmarshal([]byte(tt.body), &req); err != nil {
				t.Fatalf("unmarshal: %v", err)
			}
			err := binding.Validator.ValidateStruct(&req)
			if (err != nil) != tt.wantErr {
				t.Fatalf("validate err = %v, wantErr %v", err, tt.wantErr)
			}
		})
	}
}
