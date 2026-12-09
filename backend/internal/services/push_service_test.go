package services

import "testing"

func TestIsUnregisteredOnlyMatchesExplicitFCMErrors(t *testing.T) {
	cases := []struct {
		name string
		body string
		want bool
	}{
		{"unregistered", `{"error":{"details":[{"errorCode":"UNREGISTERED"}]}}`, true},
		{"legacy registration token", `{"error":"REGISTRATION-TOKEN-NOT-REGISTERED"}`, true},
		{"sender id mismatch", `{"error":{"details":[{"errorCode":"SENDER_ID_MISMATCH"}]}}`, true},
		{"generic not found must not delete", `{"error":{"message":"Requested entity was not found."}}`, false},
		{"invalid argument", `{"error":{"details":[{"errorCode":"INVALID_ARGUMENT"}]}}`, false},
		{"empty", ``, false},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := isUnregistered(tc.body); got != tc.want {
				t.Fatalf("isUnregistered(%q) = %v, want %v", tc.body, got, tc.want)
			}
		})
	}
}

func TestProjectIDSafeOnNilService(t *testing.T) {
	var svc *PushService
	if got := svc.ProjectID(); got != "" {
		t.Fatalf("nil ProjectID() = %q, want empty", got)
	}
}
