//go:build vynapple && with_gvisor

package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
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
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/component/proxydialer"
	"github.com/metacubex/mihomo/tunnel"
	sblog "github.com/sagernet/sing-box/log"
	sbopt "github.com/sagernet/sing-box/option"
	sbtls "github.com/sagernet/sing-box/common/tls"
	hy2 "github.com/sagernet/sing-quic/hysteria2"
	"github.com/sagernet/sing-quic/tuic"
	"github.com/sagernet/sing-shadowsocks/shadowaead"
	"github.com/sagernet/sing-shadowsocks/shadowaead_2022"
	svm "github.com/sagernet/sing-vmess"
	"github.com/gofrs/uuid/v5"
	"github.com/sagernet/sing/common/buf"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	aTLS "github.com/sagernet/sing/common/tls"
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
	const id = "12345678-1234-4234-9234-123456789012"
	for _, bad := range []string{
		strings.Replace(route, "sing-box", "unknown", 1),
		strings.Replace(route, `"sing-box"`, "123", 1),
		strings.Replace(route, "127.0.0.1", "example.org", 1),
		strings.Replace(route, "http", "ssr", 1),
		strings.Replace(route, "http", "hysteria", 1),
		strings.Replace(route, `"port"`, `"skip-cert-verify":true,"port"`, 1),
		strings.Replace(route, `"port"`, `"allow-insecure":true,"port"`, 1),
		strings.Replace(route, `"port"`, `"dialer-proxy":"a","port"`, 1),
		strings.Replace(route, `"port"`, `"dialer-proxy":"exit","port"`, 1),
		strings.Replace(route, `"port"`, `"headers":{},"port"`, 1),
		strings.Replace(route, `"port"`, `"sni":"example.org","port"`, 1),
		strings.Replace(route, `"port"`, `"client-fingerprint":"chrome","port"`, 1),
		strings.Replace(route, `"port"`, `"tls":true,"client-fingerprint":"bogus","port"`, 1),
		strings.Replace(route, `"port"`, `"reality-opts":{"public-key":"abc"},"port"`, 1),
		strings.Replace(route, `"port"`, `"fingerprint":"deadbeef","port"`, 1),
		strings.Replace(route, `"port"`, `"password":"secret","port"`, 1),
		strings.Replace(route, `"http"`, `"socks5","tls":true`, 1),
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"ss","server":"127.0.0.1","port":8388,"cipher":"aes-128-gcm","password":"pw","plugin":"obfs-local"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"trojan","server":"127.0.0.1","port":443,"password":"pw","tls":false}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"127.0.0.1","port":443,"password":"pw","tls":false}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"127.0.0.1","port":443,"password":"pw","obfs":"salamander"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"127.0.0.1","port":443,"password":"pw","obfs":"gecko","obfs-password":"x"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"hysteria2","server":"127.0.0.1","port":443,"password":"pw","obfs-password":"x"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"tuic","server":"127.0.0.1","port":443,"uuid":"` + id + `","tls":false}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"tuic","server":"127.0.0.1","port":443,"uuid":"` + id + `","congestion-controller":"invalid"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"tuic","server":"127.0.0.1","port":443,"uuid":"` + id + `","udp-relay-mode":"invalid"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","reality-opts":{"short-id":"01"}}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","reality-opts":{"public-key":"abc","extra":"no"}}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","flow":"xtls-rprx-vision"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","tls":true,"network":"xhttp"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"vmess","server":"127.0.0.1","port":443,"uuid":"` + id + `","cipher":"bogus"}]}`,
		`{"engine":"sing-box","selected":"a","proxies":[{"name":"a","type":"vmess","server":"127.0.0.1","port":443,"uuid":"` + id + `","alterId":-1}]}`,
		`{"engine":"sing-box","selected":"b","proxies":[{"name":"a","type":"http","server":"127.0.0.1","port":1080,"dialer-proxy":"b"},{"name":"b","type":"http","server":"127.0.0.1","port":1081,"dialer-proxy":"a"}]}`,
	} {
		if _, err := prepare([]byte(bad)); err == nil {
			t.Fatalf("unexpectedly accepted: %s", bad)
		}
	}
	// Exceeding 8 hops must fail.
	var hops []string
	for i := 0; i < 9; i++ {
		if i == 0 {
			hops = append(hops, `{"name":"h0","type":"http","server":"127.0.0.1","port":1000}`)
		} else {
			hops = append(hops, fmt.Sprintf(`{"name":"h%d","type":"http","server":"h%d.example","port":1000,"dialer-proxy":"h%d"}`, i, i, i-1))
		}
	}
	tooDeep := fmt.Sprintf(`{"engine":"sing-box","selected":"h8","proxies":[%s]}`, strings.Join(hops, ","))
	if _, err := prepare([]byte(tooDeep)); err == nil {
		t.Fatal("accepted 9-hop sing-box chain")
	}
}

func TestSingBoxProtocolPreflight(t *testing.T) {
	const id = "12345678-1234-4234-9234-123456789012"
	key16 := base64.StdEncoding.EncodeToString([]byte("0123456789abcdef"))
	realityPub := base64.RawURLEncoding.EncodeToString(bytes.Repeat([]byte{7}, 32))
	cases := map[string]string{
		"https":             `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"http","server":"127.0.0.1","port":443,"tls":true,"sni":"proxy.example","alpn":["http/1.1"],"client-fingerprint":"chrome"}]}`,
		"ss-aead":           `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"ss","server":"127.0.0.1","port":8388,"cipher":"aes-128-gcm","password":"secret","udp":true}]}`,
		"ss-2022":           `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"ss","server":"127.0.0.1","port":8388,"cipher":"2022-blake3-aes-128-gcm","password":"` + key16 + `","udp":true}]}`,
		"trojan-ws":         `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"trojan","server":"127.0.0.1","port":443,"password":"pw","tls":true,"sni":"t.example","network":"ws","ws-opts":{"path":"/ws","headers":{"Host":"t.example"}},"udp":true}]}`,
		"vmess-grpc":        `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vmess","server":"127.0.0.1","port":443,"uuid":"` + id + `","alterId":0,"cipher":"auto","tls":true,"sni":"v.example","network":"grpc","grpc-opts":{"grpc-service-name":"svc"},"packet-encoding":"xudp","udp":true}]}`,
		"vless-vision":      `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","flow":"xtls-rprx-vision","tls":true,"sni":"vl.example","udp":true}]}`,
		"vless-reality":     `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","flow":"xtls-rprx-vision","tls":true,"sni":"www.example.com","client-fingerprint":"chrome","reality-opts":{"public-key":"` + realityPub + `","short-id":"01ab"},"udp":true}]}`,
		"vless-httpupgrade": `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vless","server":"127.0.0.1","port":443,"uuid":"` + id + `","tls":true,"network":"httpupgrade","ws-opts":{"path":"/up","headers":{"Host":"vl.example"}}}]}`,
		"hysteria2":         `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"hysteria2","server":"127.0.0.1","port":443,"password":"pw","sni":"hy.example","obfs":"salamander","obfs-password":"obfs","udp":true}]}`,
		"tuic":              `{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"tuic","server":"127.0.0.1","port":443,"uuid":"` + id + `","password":"pw","sni":"tuic.example","congestion-controller":"bbr","udp-relay-mode":"native","alpn":["h3"],"reduce-rtt":true,"udp":true}]}`,
	}
	for name, cfg := range cases {
		t.Run(name, func(t *testing.T) {
			if _, err := prepare([]byte(cfg)); err != nil {
				t.Fatalf("preflight failed for %s: %v", name, err)
			}
		})
	}
}

func TestSingBoxMultiHopDomainChain(t *testing.T) {
	var requests atomic.Int32
	target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer target.Close()

	lastListener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer lastListener.Close()
	lastPort := lastListener.Addr().(*net.TCPAddr).Port
	go func() {
		for {
			c, e := lastListener.Accept()
			if e != nil {
				return
			}
			go func() {
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				r := bufio.NewReader(c)
				req, e := http.ReadRequest(r)
				if e != nil || req.Method != "CONNECT" || req.Host != target.Listener.Addr().String() {
					return
				}
				dest, e := net.DialTimeout("tcp", target.Listener.Addr().String(), time.Second)
				if e != nil {
					return
				}
				defer dest.Close()
				fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\n")
				go io.Copy(dest, r)
				_, _ = io.Copy(c, dest)
			}()
		}
	}()

	firstListener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer firstListener.Close()
	firstPort := firstListener.Addr().(*net.TCPAddr).Port
	expectedDomain := fmt.Sprintf("landing.invalid:%d", lastPort)
	var sawDomain atomic.Bool
	go func() {
		for {
			c, e := firstListener.Accept()
			if e != nil {
				return
			}
			go func() {
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				r := bufio.NewReader(c)
				req, e := http.ReadRequest(r)
				if e != nil || req.Method != "CONNECT" || req.Host != expectedDomain {
					return
				}
				sawDomain.Store(true)
				dest, e := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", lastPort), time.Second)
				if e != nil {
					return
				}
				defer dest.Close()
				fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\n")
				go io.Copy(dest, r)
				_, _ = io.Copy(c, dest)
			}()
		}
	}()

	data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"exit","proxies":[{"name":"start","type":"http","server":"127.0.0.1","port":%d},{"name":"exit","type":"http","server":"landing.invalid","port":%d,"dialer-proxy":"start"}]}`, firstPort, lastPort))
	route := &probeRoute{Tunnel: tunnel.Tunnel}
	entries, err := parseSelection(data, route)
	if err != nil {
		t.Fatal(err)
	}
	route.entries = entries
	client := &http.Client{
		Transport: &http.Transport{
			DialContext:       proxydialer.New(entries["GLOBAL"], false).DialContext,
			TLSClientConfig:   target.Client().Transport.(*http.Transport).TLSClientConfig,
			DisableKeepAlives: true,
		},
		Timeout: 5 * time.Second,
	}
	resp, err := client.Get(target.URL + "/ok")
	if err != nil || resp.StatusCode != http.StatusNoContent {
		t.Fatalf("sing-box domain chain failed: %v", err)
	}
	_ = resp.Body.Close()
	if !sawDomain.Load() || requests.Load() != 1 {
		t.Fatal("domain was not forwarded through front proxy")
	}
	_ = firstListener.Close()
	if _, err := client.Get(target.URL + "/ok"); err == nil || requests.Load() != 1 {
		t.Fatal("unexpected fallback after front proxy closed")
	}
}

func TestSingBoxHTTPSProxyTLS(t *testing.T) {
	proxyServer := httptest.NewUnstartedServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
	proxyServer.StartTLS()
	defer proxyServer.Close()
	var sawConnect atomic.Bool
	proxyListener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer proxyListener.Close()
	tlsListener := tls.NewListener(proxyListener, &tls.Config{Certificates: proxyServer.TLS.Certificates})
	go func() {
		for {
			c, e := tlsListener.Accept()
			if e != nil {
				return
			}
			go func() {
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				r := bufio.NewReader(c)
				req, e := http.ReadRequest(r)
				if e != nil || req.Method != "CONNECT" || req.Host != "192.0.2.5:80" {
					return
				}
				sawConnect.Store(true)
				fmt.Fprint(c, "HTTP/1.1 200 OK\r\n\r\n")
				_, _ = io.WriteString(c, "tls-proxy-ok")
			}()
		}
	}()
	port := proxyListener.Addr().(*net.TCPAddr).Port
	data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"exit","proxies":[{"name":"exit","type":"http","server":"127.0.0.1","port":%d,"tls":true}]}`, port))

	// Without test root pool, self-signed TLS cert MUST be rejected.
	untrusted, err := parseSelection(data, &probeRoute{Tunnel: tunnel.Tunnel})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if c, err := proxydialer.New(untrusted["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.5:80"); err == nil {
		_ = c.Close()
		t.Fatal("untrusted HTTPS proxy cert accepted")
	}

	// With trusted cert pool, TLS verification succeeds and tunnels data.
	trusted, err := parseSelectionWithPool(data, &probeRoute{Tunnel: tunnel.Tunnel}, proxyServer.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs)
	if err != nil {
		t.Fatal(err)
	}
	conn, err := proxydialer.New(trusted["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.5:80")
	if err != nil {
		t.Fatalf("trusted HTTPS proxy failed: %v", err)
	}
	defer conn.Close()
	got, err := io.ReadAll(conn)
	if err != nil || string(got) != "tls-proxy-ok" || !sawConnect.Load() {
		t.Fatalf("unexpected HTTPS proxy payload: %q err=%v", got, err)
	}
}

type ssTestHandler struct {
	want M.Socksaddr
}

func (h ssTestHandler) NewConnection(_ context.Context, conn net.Conn, metadata M.Metadata) error {
	defer conn.Close()
	if metadata.Destination != h.want {
		return E.New("unexpected destination")
	}
	_, err := io.WriteString(conn, "ss-ok")
	return err
}

func (ssTestHandler) NewPacketConnection(context.Context, N.PacketConn, M.Metadata) error {
	return E.New("unexpected packet")
}

func (ssTestHandler) NewError(context.Context, error) {}

func TestSingBoxShadowsocksAndTrojanAndVLESSLoopback(t *testing.T) {
	t.Run("ss-aead", func(t *testing.T) {
		const cipherName = "aes-128-gcm"
		const password = "test-password"
		service, err := shadowaead.NewService(cipherName, nil, password, 30, ssTestHandler{want: M.ParseSocksaddr("192.0.2.9:80")})
		if err != nil {
			t.Fatal(err)
		}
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
			_ = service.NewConnection(context.Background(), c, M.Metadata{
				Source: M.SocksaddrFromNet(c.RemoteAddr()),
			})
		}()
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"ss","server":"127.0.0.1","port":%d,"cipher":"%s","password":"%s"}]}`, l.Addr().(*net.TCPAddr).Port, cipherName, password))
		entries, err := parseSelection(data, &probeRoute{Tunnel: tunnel.Tunnel})
		if err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.9:80")
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("ping")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 5)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "ss-ok" {
			t.Fatalf("unexpected SS reply: %q err=%v", buf, err)
		}
	})

	t.Run("trojan-tls", func(t *testing.T) {
		const password = "trojan-test-password"
		hash := sha256.Sum224([]byte(password))
		expectedHex := hex.EncodeToString(hash[:])
		certSrv := httptest.NewUnstartedServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
		certSrv.StartTLS()
		defer certSrv.Close()
		rawL, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer rawL.Close()
		tlsL := tls.NewListener(rawL, &tls.Config{Certificates: certSrv.TLS.Certificates})
		go func() {
			c, e := tlsL.Accept()
			if e != nil {
				return
			}
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(5 * time.Second))
			hdr := make([]byte, 56+2+1+1+4+2+2)
			if _, e = io.ReadFull(c, hdr); e != nil {
				return
			}
			if string(hdr[:56]) == expectedHex && hdr[56] == '\r' && hdr[57] == '\n' && hdr[58] == 1 && hdr[59] == 1 && bytes.Equal(hdr[60:64], []byte{192, 0, 2, 7}) {
				_, _ = io.WriteString(c, "trojan-ok")
			}
		}()
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"trojan","server":"127.0.0.1","port":%d,"password":"%s","tls":true}]}`, rawL.Addr().(*net.TCPAddr).Port, password))
		entries, err := parseSelectionWithPool(data, &probeRoute{Tunnel: tunnel.Tunnel}, certSrv.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs)
		if err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.7:443")
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("hi")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 9)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "trojan-ok" {
			t.Fatalf("unexpected Trojan reply: %q err=%v", buf, err)
		}
	})

	t.Run("vless-tcp", func(t *testing.T) {
		const id = "12345678-1234-4234-9234-123456789012"
		rawID, _ := hex.DecodeString(strings.ReplaceAll(id, "-", ""))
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
			hdr := make([]byte, 1+16+1+1+2+1+4)
			if _, e = io.ReadFull(c, hdr); e != nil {
				return
			}
			if hdr[0] == 0 && bytes.Equal(hdr[1:17], rawID) && hdr[17] == 0 && hdr[18] == 1 && binary.BigEndian.Uint16(hdr[19:21]) == 80 && hdr[21] == 1 && bytes.Equal(hdr[22:26], []byte{192, 0, 2, 8}) {
				_, _ = c.Write([]byte{0, 0})
				_, _ = io.WriteString(c, "vless-ok")
				_, _ = io.Copy(io.Discard, c)
			} else {
				t.Errorf("unexpected vless header: %x", hdr)
			}
		}()
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vless","server":"127.0.0.1","port":%d,"uuid":"%s"}]}`, l.Addr().(*net.TCPAddr).Port, id))
		entries, err := parseSelection(data, &probeRoute{Tunnel: tunnel.Tunnel})
		if err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.8:80")
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("hi")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 8)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "vless-ok" {
			t.Fatalf("unexpected VLESS reply: %q err=%v", buf, err)
		}
	})
}

type quicLoopbackHandler struct {
	reply   string
	wantTCP M.Socksaddr
}

func (h quicLoopbackHandler) NewConnectionEx(_ context.Context, conn net.Conn, _ M.Socksaddr, destination M.Socksaddr, onClose N.CloseHandlerFunc) {
	defer func() {
		_ = conn.Close()
		if onClose != nil {
			onClose(nil)
		}
	}()
	if destination != h.wantTCP {
		return
	}
	_, _ = io.WriteString(conn, h.reply)
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	_, _ = io.Copy(io.Discard, conn)
}

func (quicLoopbackHandler) NewPacketConnectionEx(_ context.Context, conn N.PacketConn, _ M.Socksaddr, _ M.Socksaddr, onClose N.CloseHandlerFunc) {
	defer func() {
		_ = conn.Close()
		if onClose != nil {
			onClose(nil)
		}
	}()
	for {
		b := buf.NewPacket()
		dest, err := conn.ReadPacket(b)
		if err != nil {
			b.Release()
			return
		}
		if err := conn.WritePacket(b, dest); err != nil {
			b.Release()
			return
		}
	}
}

type testServerTLS struct {
	cfg *tls.Config
}

func (s testServerTLS) ServerName() string               { return "" }
func (s testServerTLS) SetServerName(string)             {}
func (s testServerTLS) NextProtos() []string             { return s.cfg.NextProtos }
func (s testServerTLS) SetNextProtos(p []string)         { s.cfg.NextProtos = p }
func (s testServerTLS) HandshakeTimeout() time.Duration  { return 5 * time.Second }
func (s testServerTLS) SetHandshakeTimeout(time.Duration) {}
func (s testServerTLS) STDConfig() (*tls.Config, error)  { return s.cfg, nil }
func (s testServerTLS) Client(c net.Conn) (aTLS.Conn, error) { return tls.Client(c, nil), nil }
func (s testServerTLS) Server(c net.Conn) (aTLS.Conn, error) {
	return tls.Server(c, s.cfg), nil
}
func (s testServerTLS) ServerHandshake(ctx context.Context, c net.Conn) (aTLS.Conn, error) {
	tc := tls.Server(c, s.cfg)
	return tc, tc.HandshakeContext(ctx)
}
func (s testServerTLS) Clone() aTLS.Config { return testServerTLS{cfg: s.cfg.Clone()} }
func (s testServerTLS) Start() error             { return nil }
func (s testServerTLS) Close() error             { return nil }

type vmessLoopbackHandler struct {
	want M.Socksaddr
}

func (h vmessLoopbackHandler) NewConnectionEx(_ context.Context, conn net.Conn, _ M.Socksaddr, destination M.Socksaddr, onClose N.CloseHandlerFunc) {
	defer func() {
		_ = conn.Close()
		if onClose != nil {
			onClose(nil)
		}
	}()
	if destination != h.want {
		return
	}
	_, _ = io.WriteString(conn, "vmess-ok")
	_, _ = io.Copy(io.Discard, conn)
}

func (vmessLoopbackHandler) NewPacketConnectionEx(_ context.Context, conn N.PacketConn, _ M.Socksaddr, _ M.Socksaddr, onClose N.CloseHandlerFunc) {
	_ = conn.Close()
	if onClose != nil {
		onClose(nil)
	}
}

func TestSingBoxModernProtocolsLoopback(t *testing.T) {
	t.Run("ss-2022", func(t *testing.T) {
		const cipherName = "2022-blake3-aes-128-gcm"
		key := base64.StdEncoding.EncodeToString([]byte("0123456789abcdef"))
		service, err := shadowaead_2022.NewServiceWithPassword(cipherName, key, 30, ssTestHandler{want: M.ParseSocksaddr("192.0.2.9:80")}, nil)
		if err != nil {
			t.Fatal(err)
		}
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
			_ = service.NewConnection(context.Background(), c, M.Metadata{Source: M.SocksaddrFromNet(c.RemoteAddr())})
		}()
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"ss","server":"127.0.0.1","port":%d,"cipher":"%s","password":"%s"}]}`, l.Addr().(*net.TCPAddr).Port, cipherName, key))
		entries, cleanup, err := parseSelectionWithCleanup(data, &probeRoute{Tunnel: tunnel.Tunnel}, nil)
		if err != nil {
			t.Fatal(err)
		}
		defer cleanup()
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.9:80")
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("ping")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 5)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "ss-ok" {
			t.Fatalf("unexpected SS-2022 reply: %q err=%v", buf, err)
		}
	})

	t.Run("vmess-tcp", func(t *testing.T) {
		const id = "12345678-1234-4234-9234-123456789012"
		svc := svm.NewService[string](vmessLoopbackHandler{want: M.ParseSocksaddr("192.0.2.10:80")})
		if err := svc.UpdateUsers([]string{"u"}, []string{id}, []int{0}); err != nil {
			t.Fatal(err)
		}
		if err := svc.Start(); err != nil {
			t.Fatal(err)
		}
		defer svc.Close()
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
			_ = svc.NewConnection(context.Background(), c, M.SocksaddrFromNet(c.RemoteAddr()), nil)
		}()
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vmess","server":"127.0.0.1","port":%d,"uuid":"%s","alterId":0,"cipher":"aes-128-gcm"}]}`, l.Addr().(*net.TCPAddr).Port, id))
		entries, cleanup, err := parseSelectionWithCleanup(data, &probeRoute{Tunnel: tunnel.Tunnel}, nil)
		if err != nil {
			t.Fatal(err)
		}
		defer cleanup()
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.10:80")
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("hi")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 8)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "vmess-ok" {
			t.Fatalf("unexpected VMess reply: %q err=%v", buf, err)
		}
	})

	t.Run("hysteria2-tcp-udp", func(t *testing.T) {
		certSrv := httptest.NewUnstartedServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
		certSrv.StartTLS()
		defer certSrv.Close()
		svc, err := hy2.NewService[string](hy2.ServiceOptions{
			Context:            context.Background(),
			Logger:             sblog.NewNOPFactory().Logger(),
			SalamanderPassword: "obfs-password",
			TLSConfig:          testServerTLS{cfg: &tls.Config{Certificates: certSrv.TLS.Certificates, NextProtos: []string{"h3"}}},
			Handler:            quicLoopbackHandler{reply: "hy2-ok", wantTCP: M.ParseSocksaddr("192.0.2.11:443")},
		})
		if err != nil {
			t.Fatal(err)
		}
		svc.UpdateUsers([]string{"u"}, []string{"hy2-secret"})
		pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer pc.Close()
		if err := svc.Start(pc); err != nil {
			t.Fatal(err)
		}
		defer svc.Close()
		port := pc.LocalAddr().(*net.UDPAddr).Port
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"hysteria2","server":"127.0.0.1","port":%d,"password":"hy2-secret","obfs":"salamander","obfs-password":"obfs-password","udp":true}]}`, port))
		entries, cleanup, err := parseSelectionWithCleanup(data, &probeRoute{Tunnel: tunnel.Tunnel}, certSrv.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs)
		if err != nil {
			t.Fatal(err)
		}
		defer cleanup()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.11:443")
		if err != nil {
			t.Fatalf("hysteria2 TCP failed: %v", err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("hi")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 6)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "hy2-ok" {
			t.Fatalf("unexpected Hysteria2 TCP reply: %q err=%v", buf, err)
		}
		uc, err := entries["GLOBAL"].ListenPacketContext(ctx, &C.Metadata{
			NetWork: C.UDP,
			DstIP:   netip.MustParseAddr("192.0.2.11"),
			DstPort: 5353,
		})
		if err != nil {
			t.Fatalf("hysteria2 UDP failed: %v", err)
		}
		defer uc.Close()
		dst := net.UDPAddrFromAddrPort(netip.MustParseAddrPort("192.0.2.11:5353"))
		stopSend := make(chan struct{})
		defer close(stopSend)
		go func() {
			for i := 0; i < 8; i++ {
				_, _ = uc.WriteTo([]byte("echo"), dst)
				select {
				case <-stopSend:
					return
				case <-time.After(250 * time.Millisecond):
				}
			}
		}()
		killTimer := time.AfterFunc(10*time.Second, func() { _ = uc.Close() })
		defer killTimer.Stop()
		ubuf := make([]byte, 64)
		n, _, err := uc.ReadFrom(ubuf)
		if err != nil || string(ubuf[:n]) != "echo" {
			t.Fatalf("unexpected Hysteria2 UDP reply: %q err=%v", ubuf[:n], err)
		}
	})

	t.Run("tuic-tcp", func(t *testing.T) {
		const id = "12345678-1234-4234-9234-123456789012"
		parsedID, err := uuid.FromString(id)
		if err != nil {
			t.Fatal(err)
		}
		certSrv := httptest.NewUnstartedServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
		certSrv.StartTLS()
		defer certSrv.Close()
		svc, err := tuic.NewService[string](tuic.ServiceOptions{
			Context:           context.Background(),
			Logger:            sblog.NewNOPFactory().Logger(),
			CongestionControl: "bbr",
			TLSConfig:         testServerTLS{cfg: &tls.Config{Certificates: certSrv.TLS.Certificates, NextProtos: []string{"h3"}}},
			Handler:           quicLoopbackHandler{reply: "tuic-ok", wantTCP: M.ParseSocksaddr("192.0.2.12:443")},
		})
		if err != nil {
			t.Fatal(err)
		}
		svc.UpdateUsers([]string{"u"}, [][16]byte{parsedID}, []string{"tuic-secret"})
		pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer pc.Close()
		if err := svc.Start(pc); err != nil {
			t.Fatal(err)
		}
		defer svc.Close()
		port := pc.LocalAddr().(*net.UDPAddr).Port
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"tuic","server":"127.0.0.1","port":%d,"uuid":"%s","password":"tuic-secret","congestion-controller":"bbr","alpn":["h3"],"udp":true}]}`, port, id))
		entries, cleanup, err := parseSelectionWithCleanup(data, &probeRoute{Tunnel: tunnel.Tunnel}, certSrv.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs)
		if err != nil {
			t.Fatal(err)
		}
		defer cleanup()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.12:443")
		if err != nil {
			t.Fatalf("tuic TCP failed: %v", err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("hi")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 7)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "tuic-ok" {
			t.Fatalf("unexpected TUIC TCP reply: %q err=%v", buf, err)
		}
	})

	t.Run("vless-reality-utls", func(t *testing.T) {
		const id = "12345678-1234-4234-9234-123456789012"
		rawID, _ := hex.DecodeString(strings.ReplaceAll(id, "-", ""))
		priv, err := ecdh.X25519().GenerateKey(rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		privB64 := base64.RawURLEncoding.EncodeToString(priv.Bytes())
		pubB64 := base64.RawURLEncoding.EncodeToString(priv.PublicKey().Bytes())
		target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			w.WriteHeader(http.StatusNoContent)
		}))
		defer target.Close()
		targetAddr := target.Listener.Addr().(*net.TCPAddr)
		serverCfg, err := sbtls.NewRealityServer(context.Background(), sblog.NewNOPFactory().Logger(), sbopt.InboundTLSOptions{
			Enabled:    true,
			ServerName: "reality.example",
			Reality: &sbopt.InboundRealityOptions{
				Enabled:    true,
				PrivateKey: privB64,
				ShortID:    badoption.Listable[string]{"01ab"},
				Handshake: sbopt.InboundRealityHandshakeOptions{
					ServerOptions: sbopt.ServerOptions{Server: "127.0.0.1", ServerPort: uint16(targetAddr.Port)},
				},
			},
		})
		if err != nil {
			t.Fatal(err)
		}
		l, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer l.Close()
		go func() {
			for {
				c, e := l.Accept()
				if e != nil {
					return
				}
				go func() {
					defer c.Close()
					_ = c.SetDeadline(time.Now().Add(5 * time.Second))
					tc, e := aTLS.ServerHandshake(context.Background(), c, serverCfg)
					if e != nil {
						return
					}
					defer tc.Close()
					hdr := make([]byte, 1+16+1+1+2+1+4)
					if _, e = io.ReadFull(tc, hdr); e != nil {
						return
					}
					if hdr[0] == 0 && bytes.Equal(hdr[1:17], rawID) && hdr[17] == 0 && hdr[18] == 1 && binary.BigEndian.Uint16(hdr[19:21]) == 80 && hdr[21] == 1 && bytes.Equal(hdr[22:26], []byte{192, 0, 2, 13}) {
						_, _ = tc.Write([]byte{0, 0})
						_, _ = io.WriteString(tc, "reality-ok")
						_, _ = io.Copy(io.Discard, tc)
					}
				}()
			}
		}()
		data := []byte(fmt.Sprintf(`{"engine":"sing-box","selected":"n","proxies":[{"name":"n","type":"vless","server":"127.0.0.1","port":%d,"uuid":"%s","tls":true,"sni":"reality.example","client-fingerprint":"chrome","reality-opts":{"public-key":"%s","short-id":"01ab"}}]}`, l.Addr().(*net.TCPAddr).Port, id, pubB64))
		entries, cleanup, err := parseSelectionWithCleanup(data, &probeRoute{Tunnel: tunnel.Tunnel}, nil)
		if err != nil {
			t.Fatal(err)
		}
		defer cleanup()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		conn, err := proxydialer.New(entries["GLOBAL"], false).DialContext(ctx, "tcp", "192.0.2.13:80")
		if err != nil {
			t.Fatalf("vless+reality failed: %v", err)
		}
		defer conn.Close()
		if _, err := conn.Write([]byte("hi")); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 10)
		if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "reality-ok" {
			t.Fatalf("unexpected REALITY reply: %q err=%v", buf, err)
		}
	})
}
