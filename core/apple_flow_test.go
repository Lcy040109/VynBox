//go:build vynapple && with_gvisor

package main

import (
	"bufio"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/metacubex/gvisor/pkg/tcpip/checksum"
)

const fixtureRoute = `{"selected":"exit","proxies":[{"type":"http","name":"exit","server":"127.0.0.1","port":%d}]}`

func TestRouteGuard(t *testing.T) {
	s := fmt.Sprintf(fixtureRoute, 8888)
	if _, err := prepare([]byte(s)); err != nil {
		t.Fatal(err)
	}
	for _, x := range []string{`"dialer-proxy":"exit"`, `"dialer-proxy":"missing"`, `"skip-cert-verify":true`, `"skip-cert-verify":"true"`} {
		if _, err := prepare([]byte(strings.Replace(s, "8888", "8888,"+x, 1))); err == nil {
			t.Fatal(x)
		}
	}
	for _, x := range []string{"direct", "reject", "ssh"} {
		if _, err := prepare([]byte(strings.Replace(s, "http", x, 1))); err == nil {
			t.Fatal(x)
		}
	}
}

func TestPacketFlowDNSViaHTTP(t *testing.T) {
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	received := make(chan string, 1)
	go func() {
		conn, e := l.Accept()
		if e != nil {
			return
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(5 * time.Second))
		r := bufio.NewReader(conn)
		req, e := http.ReadRequest(r)
		if e != nil {
			return
		}
		received <- req.Method + " " + req.Host
		fmt.Fprint(conn, "HTTP/1.1 200 Connection established\r\n\r\n")
		reply := make([]byte, 14)
		if _, e = io.ReadFull(r, reply); e != nil {
			return
		}
		reply[4] = 0x81
		_, _ = conn.Write(reply)
	}()
	d, err := openFlow([]byte(fmt.Sprintf(fixtureRoute, l.Addr().(*net.TCPAddr).Port)))
	if err != nil {
		t.Fatal(err)
	}
	defer d.Close()
	pkt := []byte{0x45, 0, 0, 40, 0, 0, 0, 0, 64, 17, 0, 0, 198, 18, 0, 1, 1, 1, 1, 1, 0x23, 0x45, 0, 53, 0, 20, 0, 0, 0xab, 0xcd, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0}
	binary.BigEndian.PutUint16(pkt[10:], ^checksum.Checksum(pkt[:20], 0))
	if !d.input(pkt) {
		t.Fatal("ingress rejected")
	}
	out := make(chan []byte, 1)
	go func() { out <- d.output() }()
	select {
	case msg := <-received:
		if msg != "CONNECT 1.1.1.1:53" {
			t.Fatal(msg)
		}
	case <-time.After(6 * time.Second):
		t.Fatal("proxy not reached")
	}
	select {
	case data := <-out:
		if len(data) != 40 || data[28] != 0xab || data[30] != 0x81 || data[23] != 0x45 {
			t.Fatalf("reply %x", data)
		}
	case <-time.After(6 * time.Second):
		t.Fatal("missing output")
	}
}
