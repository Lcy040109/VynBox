package tunnel

import (
	"context"
	"errors"
	"github.com/metacubex/mihomo/component/resolver"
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

func TestAppBackendRejectsUnsafeDomainUDP(t *testing.T) {
	defer SetAppBackend(false, nil)
	SetAppBackend(true, &fixtureBackend{})
	meta := &C.Metadata{NetWork: C.UDP, Host: "blocked.invalid"}
	if p, _, err := resolveMetadata(meta); err == nil || p != nil {
		t.Fatal("domain UDP lost routing context")
	}
	SetAppBackend(true, nil)
	if _, err := resolver.RelayDnsPacket(context.Background(), nil, nil); !errors.Is(err, context.Canceled) {
		t.Fatal("DNS was not blocked before parsing")
	}
	SetAppBackend(false, nil)
	if _, err := resolver.RelayDnsPacket(context.Background(), nil, nil); errors.Is(err, context.Canceled) {
		t.Fatal("DNS still blocked")
	}
}
