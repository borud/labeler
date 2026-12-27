package printer

import (
	"strings"
	"testing"

	"github.com/borud/xprinter/pkg/xprinter"
)

func TestOnlyLabelPrintersAreDiscovered(t *testing.T) {
	tests := []struct {
		name   string
		device xprinter.Device
		want   bool
	}{
		{"known model", xprinter.Device{Model: "XP-420B", Recognised: true}, true},
		{"TSPL vendor", xprinter.Device{VendorID: 0x2d37, Model: "XP-365B"}, true},
		{"advertises TSPL", xprinter.Device{Model: "LP-80", Commands: []string{"ESC/POS", "TSPL2"}}, true},
		{"laser printer", xprinter.Device{VendorID: 0x03f0, Model: "HP LaserJet M404", Commands: []string{"PJL", "PCL", "POSTSCRIPT"}}, false},
		{"DYMO", xprinter.Device{VendorID: 0x0922, Model: "LabelWriter 450 DUO Label"}, false},
		{"nothing known", xprinter.Device{Target: "/dev/usb/lp2"}, false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := labelPrinter(tt.device); got != tt.want {
				t.Errorf("labelPrinter = %v, want %v", got, tt.want)
			}
		})
	}
}

func TestNotReadySaysWhatToDo(t *testing.T) {
	tests := []struct {
		name   string
		status xprinter.Status
		want   string
	}{
		{"out of labels", xprinter.Status{State: xprinter.StateError, Fault: xprinter.FaultNone, MediaFault: xprinter.MediaFaultPaperEmpty}, "out of labels"},
		{"lid open", xprinter.Status{State: xprinter.StateError, Fault: xprinter.FaultNone, MediaFault: xprinter.MediaFaultHeadOpen}, "lid is open"},
		{"overheating", xprinter.Status{State: xprinter.StateError, Fault: xprinter.FaultHeadOverheat, MediaFault: xprinter.MediaFaultNone}, "overheating"},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if got := notReadyReason(tt.status); !strings.Contains(got, tt.want) {
				t.Errorf("notReadyReason = %q, want it to mention %q", got, tt.want)
			}
		})
	}
}

func TestOffsetFollowsTheLabelOver(t *testing.T) {
	tests := []struct {
		name string
		job  Job
		want int
	}{
		{"no offset", Job{}, 0},
		{"right", Job{OffsetXDots: 20}, 20},
		{"left", Job{OffsetXDots: -20}, -20},
		{"right with the label turned", Job{OffsetXDots: 20, Rotate180: true}, -20},
	}
	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			if got := offsetX(tc.job); got != tc.want {
				t.Errorf("offsetX = %d, want %d", got, tc.want)
			}
		})
	}
}
