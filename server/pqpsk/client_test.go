package pqpsk

import (
	"context"
	"errors"
	"net"
	"strings"
	"sync"
	"testing"
)

type recordingEngine struct {
	mutex sync.Mutex
	sets  []string
	fail  bool
}

func (e *recordingEngine) Set(lines string) error {
	e.mutex.Lock()
	defer e.mutex.Unlock()
	e.sets = append(e.sets, lines)
	if e.fail {
		return errors.New("refused")
	}
	return nil
}

var testInstallation = Installation{Private: Key{1}, Server: Key{2}, PSK: Key{3}}

// serveWith runs one exchange on the far end of a pipe, finishing it with
// finish, and hands the near end to the client.
func serveWith(finish func(net.Conn, Offered)) Dial {
	return func(context.Context) (net.Conn, error) {
		client, server := net.Pipe()
		go func() {
			defer server.Close()
			offered, err := Answer(server, testInstallation.PSK)
			if err != nil {
				return
			}
			finish(server, offered)
		}()
		return client, nil
	}
}

func TestASuccessfulExchangeLeavesTheSessionOnTheNewKeys(t *testing.T) {
	engine := &recordingEngine{}
	var offered Offered
	dial := serveWith(func(connection net.Conn, answer Offered) {
		offered = answer
		if AwaitConfirm(connection) == nil {
			_ = Confirmed(connection)
		}
	})

	state, err := Negotiate(context.Background(), dial, engine, testInstallation)
	if err != nil || state != StateActive {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}
	if len(engine.sets) != 1 {
		t.Fatalf("%d sets", len(engine.sets))
	}
	if !strings.Contains(engine.sets[0], "preshared_key="+offered.PSK.Hex()) ||
		!strings.Contains(engine.sets[0], "public_key="+testInstallation.Server.Hex()+"\nupdate_only=true") {
		t.Fatalf("the switch was %q", engine.sets[0])
	}
}

func TestAnUnconfirmedSwitchGoesBackToTheInstallationKeys(t *testing.T) {
	engine := &recordingEngine{}
	dial := serveWith(func(connection net.Conn, _ Offered) {
		_ = AwaitConfirm(connection)
		_ = Refuse(connection, RefusedExpired)
	})

	state, err := Negotiate(context.Background(), dial, engine, testInstallation)
	if err == nil || state != StateFallback {
		t.Fatalf("Negotiate = %v, %v", state, err)
	}
	if len(engine.sets) != 2 || engine.sets[1] != SwitchLines(testInstallation.Private, testInstallation.Server, testInstallation.PSK) {
		t.Fatalf("the sets were %q", engine.sets)
	}
}

func TestAServerThatStopsAnsweringIsLeftOnTheInstallationKeys(t *testing.T) {
	engine := &recordingEngine{}
	dial := serveWith(func(net.Conn, Offered) {})

	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan State, 1)
	go func() {
		state, _ := Negotiate(ctx, dial, engine, testInstallation)
		done <- state
	}()
	cancel()
	if state := <-done; state != StateFallback {
		t.Fatalf("state = %v", state)
	}
	engine.mutex.Lock()
	defer engine.mutex.Unlock()
	if len(engine.sets) == 2 && engine.sets[1] != SwitchLines(testInstallation.Private, testInstallation.Server, testInstallation.PSK) {
		t.Fatalf("the sets were %q", engine.sets)
	}
}

func TestAPeerThatIsNotThereChangesNothing(t *testing.T) {
	engine := &recordingEngine{}
	dial := func(context.Context) (net.Conn, error) { return nil, errors.New("connection refused") }

	state, err := Negotiate(context.Background(), dial, engine, testInstallation)
	if err == nil || state != StateFallback || len(engine.sets) != 0 {
		t.Fatalf("Negotiate = %v, %v with %d sets", state, err, len(engine.sets))
	}
}

func TestAnEngineThatRefusesTheSwitchIsPutBack(t *testing.T) {
	engine := &recordingEngine{fail: true}
	dial := serveWith(func(net.Conn, Offered) {})

	state, err := Negotiate(context.Background(), dial, engine, testInstallation)
	if err == nil || state != StateFallback || len(engine.sets) != 2 {
		t.Fatalf("Negotiate = %v, %v with %d sets", state, err, len(engine.sets))
	}
}

func TestTheInstallationIsReadFromTheConfiguration(t *testing.T) {
	configuration := "private_key=" + Key{1}.Hex() + "\n" +
		"jc=4\n" +
		"public_key=" + Key{2}.Hex() + "\n" +
		"preshared_key=" + Key{3}.Hex() + "\n" +
		"endpoint=192.0.2.1:51820\n" +
		"public_key=" + Key{4}.Hex() + "\n" +
		"preshared_key=" + Key{5}.Hex() + "\n"
	installation, err := InstallationOf(configuration)
	if err != nil || installation != testInstallation {
		t.Fatalf("InstallationOf = %+v, %v", installation, err)
	}
	withoutPSK, err := InstallationOf("private_key=" + Key{1}.Hex() + "\npublic_key=" + Key{2}.Hex() + "\n")
	if err != nil || !withoutPSK.PSK.IsZero() {
		t.Fatalf("InstallationOf without a preshared key = %+v, %v", withoutPSK, err)
	}
	if _, err := InstallationOf("jc=4\n"); err == nil {
		t.Fatal("a configuration without keys was read")
	}
	for name, half := range map[string]string{
		"without a peer":        "private_key=" + Key{1}.Hex() + "\njc=4\n",
		"without a private key": "public_key=" + Key{2}.Hex() + "\npreshared_key=" + Key{3}.Hex() + "\n",
	} {
		if installation, err := InstallationOf(half); err == nil {
			t.Errorf("a configuration %s was read as %+v", name, installation)
		}
	}
}
