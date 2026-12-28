package awgrouter

import "testing"

func TestAResolverIsNotAskedWithoutASession(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	answered, err := subject.ResolverAnswers("172.29.172.254", 100)
	if err == nil {
		t.Errorf("a router with no tunnel answered %v instead of saying it cannot ask", answered)
	}
}

func TestAnUnreadableResolverIsRefused(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	if _, err := subject.ResolverAnswers("not-an-address", 100); err == nil {
		t.Error("an unreadable resolver address was accepted")
	}
}

func TestAResolverIsNotCheckedWithoutASession(t *testing.T) {
	subject := NewRouter(nil, nil, nil)

	if answer, err := subject.CheckResolver("192.0.2.53", "https", 100); err == nil {
		t.Errorf("a router with no tunnel answered %q instead of saying it cannot ask", answer)
	}
	if _, err := subject.CheckResolver("not-an-address", "https", 100); err == nil {
		t.Error("an unreadable resolver address was accepted")
	}
}
