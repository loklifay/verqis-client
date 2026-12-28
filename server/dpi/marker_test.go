package dpi

import (
	"bytes"
	"encoding/json"
	"testing"
)

func TestAPositionIsReadTheWayZapretWritesIt(t *testing.T) {
	for text, want := range map[string]Marker{
		"1":         {Landmark: LandmarkAbsolute, Offset: 1},
		"-3":        {Landmark: LandmarkAbsolute, Offset: -3},
		"midsld":    {Landmark: LandmarkMidSLD},
		"method+2":  {Landmark: LandmarkMethod, Offset: 2},
		"endhost-4": {Landmark: LandmarkEndHost, Offset: -4},
		"host+1":    {Landmark: LandmarkHost, Offset: 1},
		"SLD":       {Landmark: LandmarkSLD},
	} {
		marker, err := ParseMarker(text)
		if err != nil {
			t.Fatalf("%q: %v", text, err)
		}
		if marker != want {
			t.Errorf("%q read as %+v, wanted %+v", text, marker, want)
		}
	}
}

func TestAPositionThatIsNeitherANumberNorALandmarkIsRefused(t *testing.T) {
	for _, text := range []string{"", "sniext", "midsld+", "+", "host+x"} {
		if marker, err := ParseMarker(text); err == nil {
			t.Errorf("%q was read as %+v rather than refused", text, marker)
		}
	}
}

// A strategy travels as JSON and comes back as text on the screen that wrote
// it, so the two directions have to agree.
func TestAPositionSurvivesTheRoundTrip(t *testing.T) {
	document := []byte(`["1", "midsld", "method+2", 8]`)

	var markers []Marker
	if err := json.Unmarshal(document, &markers); err != nil {
		t.Fatal(err)
	}
	written, err := json.Marshal(markers)
	if err != nil {
		t.Fatal(err)
	}
	if string(written) != `["1","midsld","method+2","8"]` {
		t.Errorf("came back as %s", written)
	}
}

func TestTheMiddleOfTheSecondLevelIsInsideTheNameItself(t *testing.T) {
	payload := []byte("GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n")
	const name = "www.example.com"

	start := indexFold(payload, name)
	if start < 0 {
		t.Fatal("the name is not where the request put it")
	}

	for text, want := range map[string]int{
		"host":    start,
		"endhost": start + len(name),
		"sld":     start + len("www."),
		"midsld":  start + len("www.") + len("example")/2,
	} {
		marker, err := ParseMarker(text)
		if err != nil {
			t.Fatal(err)
		}
		position, ok := marker.Resolve(payload, name)
		if !ok {
			t.Fatalf("%q resolved to nothing", text)
		}
		if position != want {
			t.Errorf("%q resolved to %d, wanted %d", text, position, want)
		}
	}
}

// A name written in one case and matched in another is the normal case for
// HTTP: rules and the classifier lowercase names, and the program that wrote
// the request did not.
func TestANameIsFoundWhateverCaseItWasWrittenIn(t *testing.T) {
	payload := []byte("GET / HTTP/1.1\r\nHost: WWW.Example.COM\r\n\r\n")
	marker, err := ParseMarker("host")
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := marker.Resolve(payload, "www.example.com"); !ok {
		t.Error("the name was not found in a request that spelled it differently")
	}
}

func TestAPositionOutsideThePayloadIsDropped(t *testing.T) {
	payload := []byte("GET / HTTP/1.1\r\n")

	for _, text := range []string{"0", "400", "-400", "midsld"} {
		marker, err := ParseMarker(text)
		if err != nil {
			t.Fatal(err)
		}
		// The name is empty on purpose: a landmark of a name the flow does not carry cannot be honoured.
		if position, ok := marker.Resolve(payload, ""); ok {
			t.Errorf("%q resolved to %d in a payload of %d bytes", text, position, len(payload))
		}
	}
}

// A request may name its host before the header does — an absolute target, a
// query — and the position is the one in the header, where a censor reads it.
func TestANamePositionIsTheOneInTheHostHeader(t *testing.T) {
	payload := []byte("GET http://www.example.com/?u=www.example.com HTTP/1.1\r\nHost:  www.example.com\r\n\r\n")
	marker, err := ParseMarker("host")
	if err != nil {
		t.Fatal(err)
	}
	position, ok := marker.Resolve(payload, "www.example.com")
	if want := bytes.LastIndex(payload, []byte("www.example.com")); !ok || position != want {
		t.Errorf("the host resolved to %d (%v), want %d", position, ok, want)
	}
}

// A handshake that came in several records may have its name split by a
// record header. The name is still found, and each position lands on the byte
// it names rather than on the header between.
func TestANameSplitByARecordHeaderIsStillFound(t *testing.T) {
	const name = "www.example.com"
	single := hello(name)
	at := bytes.Index(single, []byte(name)) - recordHeader + len("www.ex")
	payload := inRecords(single, at)

	for text, want := range map[string]string{"host": "w", "midsld": "m", "endhost": ""} {
		marker, err := ParseMarker(text)
		if err != nil {
			t.Fatal(err)
		}
		position, ok := marker.Resolve(payload, name)
		if !ok {
			t.Fatalf("%q resolved to nothing in a name split by a record", text)
		}
		if want != "" && string(payload[position]) != want {
			t.Errorf("%q landed on %q, want %q", text, payload[position], want)
		}
		if text == "endhost" && string(payload[position-len(".com"):position]) != ".com" {
			t.Errorf("endhost landed past %q", payload[position-len(".com"):position])
		}
	}
}
