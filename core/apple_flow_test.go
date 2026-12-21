//go:build vynapple && with_gvisor

package main

import (
	"bufio"
	"bytes"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"sync/atomic"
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
	for _, engine := range []string{"mihomo", "sing-box"} {
		t.Run(engine, func(t *testing.T) {
			checkPacketFlowDNSViaHTTP(t, engine)
		})
	}
}

func checkPacketFlowDNSViaHTTP(t *testing.T, engine string) {
	fixtureRoute := strings.Replace(fixtureRoute, `"selected"`, `"engine":"`+engine+`","selected"`, 1)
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

// Exercise both real CONNECT hops and verified TLS on loopback. No external
// target can be reached: each listener only accepts its fixed successor.
func TestProbeThroughTwoProxies(t *testing.T) {
	var requests atomic.Int32
	target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		if r.URL.Path == "/redirect" {
			http.Redirect(w, r, "/ok", 302)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer target.Close()
	connect := func(next string) (int, func()) {
		l, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		go func() {
			for {
				c, err := l.Accept()
				if err != nil {
					return
				}
				go func() {
					defer c.Close()
					_ = c.SetDeadline(time.Now().Add(5 * time.Second))
					r := bufio.NewReader(c)
					req, err := http.ReadRequest(r)
					if err != nil || req.Method != "CONNECT" || req.Host != next {
						return
					}
					dest, err := net.DialTimeout("tcp", next, time.Second)
					if err != nil {
						return
					}
					defer dest.Close()
					fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\n")
					go io.Copy(dest, r)
					_, _ = io.Copy(c, dest)
				}()
			}
		}()
		return l.Addr().(*net.TCPAddr).Port, func() { _ = l.Close() }
	}
	last, closeLast := connect(target.Listener.Addr().String())
	defer closeLast()
	first, closeFirst := connect(fmt.Sprintf("127.0.0.1:%d", last))
	defer closeFirst()
	data := []byte(fmt.Sprintf(`{"proxies":[{"name":"start","type":"http","server":"127.0.0.1","port":%d},{"name":"exit","type":"http","server":"127.0.0.1","port":%d,"dialer-proxy":"start"}],"selected":"exit"}`, first, last))
	cfg := target.Client().Transport.(*http.Transport).TLSClientConfig
	if ms, err := checkPath(data, target.URL+"/ok", cfg); err != nil || ms < 1 {
		t.Fatal("TLS path failed")
	}
	if _, err := checkPath(data, target.URL+"/redirect", cfg); err == nil {
		t.Fatal("redirect accepted")
	}
	closeFirst()
	if _, err := checkPath(data, target.URL+"/ok", cfg); err == nil || requests.Load() != 2 {
		t.Fatal("unapproved fallback")
	}
}

func TestIPv6UDPThroughSOCKS(t *testing.T) {
	for _, engine := range []string{"mihomo", "sing-box"} {
		t.Run(engine, func(t *testing.T) {
			checkIPv6UDPThroughSOCKS(t, engine)
		})
	}
}

func checkIPv6UDPThroughSOCKS(t *testing.T, engine string) {
	fixtureRoute := strings.Replace(fixtureRoute, `"selected"`, `"engine":"`+engine+`","selected"`, 1)
	ctrl, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ctrl.Close()
	relay, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer relay.Close()
	go func() {
		c, e := ctrl.Accept()
		if e != nil {
			return
		}
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		msg := make([]byte, 10)
		if _, e = io.ReadFull(c, msg[:3]); e != nil || !bytes.Equal(msg[:3], []byte{5, 1, 0}) {
			return
		}
		_, _ = c.Write([]byte{5, 0})
		if _, e = io.ReadFull(c, msg); e != nil || msg[1] != 3 {
			return
		}
		port := relay.LocalAddr().(*net.UDPAddr).Port
		_, _ = c.Write([]byte{5, 0, 0, 1, 127, 0, 0, 1, byte(port >> 8), byte(port)})
		_, _ = io.Copy(io.Discard, c)
	}()
	config := strings.Replace(fmt.Sprintf(fixtureRoute, ctrl.Addr().(*net.TCPAddr).Port), `"http"`, `"socks5","udp":true`, 1)
	d, err := openFlow([]byte(config))
	if err != nil {
		t.Fatal(err)
	}
	defer d.Close()
	ip := make([]byte, 52)
	ip[0], ip[5], ip[6], ip[7] = 0x60, 12, 17, 64
	src := netip.MustParseAddr("fd00:76:79::1").As16()
	dst := netip.MustParseAddr("2001:db8:1::2").As16()
	copy(ip[8:], src[:])
	copy(ip[24:], dst[:])
	copy(ip[40:], []byte{0x27, 0x33, 0x21, 0x23, 0, 12, 0, 0, 1, 2, 3, 4})
	sum := checksum.Checksum(ip[8:], 12+17)
	binary.BigEndian.PutUint16(ip[46:], ^sum)
	if !d.input(ip) {
		t.Fatal("input")
	}
	_ = relay.SetReadDeadline(time.Now().Add(4 * time.Second))
	datagram := make([]byte, 1280)
	n, remote, err := relay.ReadFrom(datagram)
	if err != nil || n != 26 || datagram[3] != 4 || !bytes.Equal(datagram[4:20], dst[:]) || !bytes.Equal(datagram[20:22], ip[42:44]) {
		t.Fatalf("SOCKS relay received %d bytes: %v", n, err)
	}
	if _, err = relay.WriteTo(datagram[:n], remote); err != nil {
		t.Fatal(err)
	}
	out := make(chan []byte, 1)
	go func() { out <- d.output() }()
	select {
	case p := <-out:
		if len(p) != 52 || !bytes.Equal(p[8:24], dst[:]) || !bytes.Equal(p[48:], ip[48:]) {
			t.Fatal("wrong IPv6 payload")
		}
	case <-time.After(4 * time.Second):
		t.Fatal("missing IPv6 reply")
	}
}

func tcpSegment(flags byte, seq, ack uint32, data string) []byte {
	packet := make([]byte, 40+len(data))
	copy(packet, []byte{0x45, 0, 0, 0, 0, 1, 0, 0, 64, 6, 0, 0, 198, 18, 0, 1, 192, 0, 2, 2, 0x33, 0x55, 0, 80})
	binary.BigEndian.PutUint16(packet[2:], uint16(len(packet)))
	binary.BigEndian.PutUint16(packet[10:], ^checksum.Checksum(packet[:20], 0))
	binary.BigEndian.PutUint32(packet[24:], seq)
	binary.BigEndian.PutUint32(packet[28:], ack)
	packet[32], packet[33], packet[34] = 0x50, flags, 0x7f
	copy(packet[40:], data)
	binary.BigEndian.PutUint16(packet[36:], ^checksum.Checksum(packet[12:], uint16(len(packet)-20+6)))
	return packet
}

func TestIPv4PacketFlowTCP(t *testing.T) {
	for _, engine := range []string{"mihomo", "sing-box"} {
		t.Run(engine, func(t *testing.T) {
			checkIPv4PacketFlowTCP(t, engine)
		})
	}
}

func checkIPv4PacketFlowTCP(t *testing.T, engine string) {
	fixtureRoute := strings.Replace(fixtureRoute, `"selected"`, `"engine":"`+engine+`","selected"`, 1)
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	go func() {
		c, e := l.Accept()
		if e != nil {
			return
		}
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		reader := bufio.NewReader(c)
		req, e := http.ReadRequest(reader)
		if e != nil || req.Method != "CONNECT" || req.Host != "192.0.2.2:80" {
			return
		}
		fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\n")
		line, e := reader.ReadString('\n')
		if e == nil && line == "request\n" {
			fmt.Fprint(c, "fixture response")
		}
	}()
	d, err := openFlow([]byte(fmt.Sprintf(fixtureRoute, l.Addr().(*net.TCPAddr).Port)))
	if err != nil {
		t.Fatal(err)
	}
	defer d.Close()
	timer := time.AfterFunc(5*time.Second, d.cancel)
	defer timer.Stop()
	d.input(tcpSegment(2, 10, 0, ""))
	syn := d.output()
	if len(syn) < 40 || syn[33]&18 != 18 || binary.BigEndian.Uint32(syn[28:]) != 11 {
		t.Fatal("missing SYN/ACK")
	}
	ack := binary.BigEndian.Uint32(syn[24:]) + 1
	d.input(tcpSegment(16, 11, ack, ""))
	d.input(tcpSegment(24, 11, ack, "request\n"))
	for {
		reply := d.output()
		if len(reply) < 40 {
			t.Fatal("missing response")
		}
		offset := 20 + int(reply[32]>>4)*4
		if offset < len(reply) && string(reply[offset:]) == "fixture response" {
			d.input(tcpSegment(16, 19, ack+uint32(len(reply)-offset), ""))
			break
		}
	}
}

func TestAppleLinkPreflight(t *testing.T) {
	const id = "12345678-1234-4234-9234-123456789012"
	const host = "@127.0.0.1:443"
	vm := base64.StdEncoding.EncodeToString([]byte(`{"v":"2","ps":"vm","add":"127.0.0.1","port":"443","id":"` + id + `","aid":"0","net":"tcp","type":"none"}`))
	links := []string{
		"socks5://test:p%40ss@127.0.0.1:1080",
		"http://test:p%40ss@127.0.0.1:3128",
		"https://test:p%40ss@127.0.0.1:443",
		"vless://" + id + host + "?security=tls&type=tcp#vl",
		"vmess://" + vm,
		"trojan://test" + host + "#tr",
		"ss://" + base64.StdEncoding.EncodeToString([]byte("aes-128-gcm:test")) + host + "#ss",
		"hysteria2://test" + host + "?sni=example.invalid#hy",
		"tuic://" + id + ":test" + host + "?sni=example.invalid&congestion_control=bbr&alpn=h3#tuic",
	}
	for i, link := range links {
		t.Run(strings.Split(link, ":")[0], func(t *testing.T) {
			p, err := convertShareLinks(link)
			if err != nil || len(p) != 1 {
				t.Fatal("link rejected")
			}
			if i < 3 && (p[0]["username"] != "test" || p[0]["password"] != "p@ss") {
				t.Fatal("credentials lost")
			}
			if i == 2 && p[0]["tls"] != true {
				t.Fatal("TLS lost")
			}
			p[0]["name"] = "node-1"
			encoded, err := json.Marshal(selection{Selected: "node-1", Proxies: p})
			if err != nil {
				t.Fatal(err)
			}
			if _, err = prepare(encoded); err != nil {
				t.Fatal("preflight failed")
			}
		})
	}
}

func TestEngineGuard(t *testing.T) {
	route := strings.Replace(fmt.Sprintf(fixtureRoute, 9999), "{", `{"engine":"sing-box",`, 1)
	for _, bad := range []string{
		strings.Replace(route, "sing-box", "unknown", 1),
		strings.Replace(route, `"sing-box"`, "123", 1),
		strings.Replace(route, "127.0.0.1", "example.org", 1),
		strings.Replace(route, "http", "vless", 1),
		strings.Replace(route, `"port"`, `"tls":true,"port"`, 1),
		strings.Replace(route, `"port"`, `"dialer-proxy":"a","port"`, 1),
		strings.Replace(route, `"port"`, `"headers":{},"port"`, 1),
	} {
		if _, err := prepare([]byte(bad)); err == nil {
			t.Fatal("unexpected fallback")
		}
	}
}
