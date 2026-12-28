package dials

import (
	"bufio"
	"fmt"
	"net"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	"golang.org/x/net/proxy"
)

// echoing answers every line with itself.
func echoing(t *testing.T) string {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	go func() {
		for {
			connection, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer connection.Close()
				reader := bufio.NewReader(connection)
				for {
					line, err := reader.ReadString('\n')
					if err != nil {
						return
					}
					if _, err := connection.Write([]byte(line)); err != nil {
						return
					}
				}
			}()
		}
	}()
	return listener.Addr().String()
}

// relaying starts a core with a SOCKS inbound and a direct outbound, and opens
// one connection through it to [target].
func relaying(t *testing.T, target string) (*core.Instance, net.Conn) {
	t.Helper()
	port := freePort(t)
	document := fmt.Sprintf(`{
  "log": {"loglevel": "none"},
  "inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "socks"}],
  "outbounds": [{"protocol": "freedom"}]
}`, port)
	instance, err := core.StartInstance("json", []byte(document))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
	socks, err := proxy.SOCKS5("tcp", fmt.Sprintf("127.0.0.1:%d", port), nil, proxy.Direct)
	if err != nil {
		t.Fatal(err)
	}
	connection, err := socks.Dial("tcp", target)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = connection.Close() })
	return instance, connection
}

func echoes(connection net.Conn) error {
	if err := connection.SetDeadline(time.Now().Add(3 * time.Second)); err != nil {
		return err
	}
	if _, err := connection.Write([]byte("ping\n")); err != nil {
		return err
	}
	_, err := bufio.NewReader(connection).ReadString('\n')
	return err
}

func TestCloseStopped(t *testing.T) {
	Install()
	target := echoing(t)

	t.Run("ends what a stopped instance relayed", func(t *testing.T) {
		instance, connection := relaying(t, target)
		if err := echoes(connection); err != nil {
			t.Fatalf("no echo before the stop: %v", err)
		}

		if err := instance.Close(); err != nil {
			t.Fatal(err)
		}
		CloseStopped()

		if err := echoes(connection); err == nil {
			t.Error("the connection still relays after the stop")
		}
	})

	t.Run("leaves a running instance its connections", func(t *testing.T) {
		running, kept := relaying(t, target)
		stopped, _ := relaying(t, target)
		if err := echoes(kept); err != nil {
			t.Fatalf("no echo before the stop: %v", err)
		}

		if err := stopped.Close(); err != nil {
			t.Fatal(err)
		}
		CloseStopped()

		if !running.IsRunning() {
			t.Fatal("the running instance stopped")
		}
		if err := echoes(kept); err != nil {
			t.Errorf("the running instance lost its connection: %v", err)
		}
	})
}

// TestNothingIsDialedAfterTheStop has a request wait for a server that is down
// while the core stops, and the server come up right after.
func TestNothingIsDialedAfterTheStop(t *testing.T) {
	Install()
	const vless = `{"protocol": "vless", "settings": {"address": "127.0.0.1", "port": %d,
		"id": "b831381d-6324-4d53-ad4f-8cda48b30811", "encryption": "none"%s}}`
	for _, test := range []struct {
		name     string
		document func(server int) string
		target   string
	}{
		{"by an outbound that tries again", func(server int) string {
			return fmt.Sprintf(`"outbounds": [`+vless+`]`, server, "")
		}, "192.0.2.1:80"},
		{"by an outbound that shares its connection", func(server int) string {
			return fmt.Sprintf(`"outbounds": [`+vless+`]`, server, `, "multiplex": {"enabled": true}`)
		}, "192.0.2.1:80"},
		{"by a resolver", func(server int) string {
			return fmt.Sprintf(`"dns": {"servers": ["tcp+local://127.0.0.1:%d"]},
				"outbounds": [{"protocol": "freedom", "targetStrategy": "ForceIP"}]`, server)
		}, "name.invalid:80"},
	} {
		t.Run(test.name, func(t *testing.T) {
			t.Parallel()
			inbound, server := freePort(t), freePort(t)
			instance, err := core.StartInstance("json", fmt.Appendf(nil, `{
				"log": {"loglevel": "none"},
				"inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "socks"}],
				%s
			}`, inbound, test.document(server)))
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { _ = instance.Close() })
			socks, err := proxy.SOCKS5("tcp", fmt.Sprintf("127.0.0.1:%d", inbound), nil, proxy.Direct)
			if err != nil {
				t.Fatal(err)
			}
			connection, err := socks.Dial("tcp", test.target)
			if err != nil {
				t.Fatal(err)
			}
			defer connection.Close()
			if _, err := connection.Write([]byte("ping\n")); err != nil {
				t.Fatal(err)
			}
			time.Sleep(250 * time.Millisecond)

			if err := instance.Close(); err != nil {
				t.Fatal(err)
			}
			CloseStopped()

			listener, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", server))
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			// Past the last of the core's attempts.
			_ = listener.(*net.TCPListener).SetDeadline(time.Now().Add(3 * time.Second))
			if late, err := listener.Accept(); err == nil {
				_ = late.Close()
				t.Error("the server was dialed after the stop")
			}
		})
	}
}

func freePort(t *testing.T) int {
	t.Helper()
	free, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer free.Close()
	return free.Addr().(*net.TCPAddr).Port
}

func TestClosed(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	connection, err := net.Dial("tcp", listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}

	if closed(connection) {
		t.Error("an open connection reads as closed")
	}
	_ = connection.Close()
	if !closed(connection) {
		t.Error("a closed connection reads as open")
	}

	pipe, other := net.Pipe()
	defer other.Close()
	_ = pipe.Close()
	if closed(pipe) {
		t.Error("a connection without a descriptor reads as closed")
	}
}
