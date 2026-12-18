package tunnel

import (
	C "github.com/metacubex/mihomo/constant"
	"testing"
)

type fixtureBackend struct{ C.Proxy }

func TestAppBackendClosedDuringTransition(t *testing.T) {
	defer SetAppBackend(false, nil)
	for _, network := range []C.NetWork{C.TCP, C.UDP} {
		meta := &C.Metadata{NetWork: network, SpecialProxy: "DIRECT"}
		SetAppBackend(true, nil)
		p, _, err := resolveMetadata(meta)
		if err == nil || p != nil {
			t.Fatal("closed gate forwarded traffic")
		}
		expected := &fixtureBackend{}
		SetAppBackend(true, expected)
		p, _, err = resolveMetadata(meta)
		if err != nil || p != expected {
			t.Fatal("backend not selected")
		}
		SetAppBackend(false, nil)
		if appBackend.Load() != nil {
			t.Fatal("failed to release backend")
		}
	}
}
