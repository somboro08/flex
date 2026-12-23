package database

import "testing"

func TestPoolerSafeDSN(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want string
	}{
		{
			name: "adds exec mode",
			in:   "postgresql://u:p@host:5432/db?sslmode=require",
			want: "postgresql://u:p@host:5432/db?default_query_exec_mode=exec&sslmode=require",
		},
		{
			name: "keeps explicit mode",
			in:   "postgresql://u:p@host:5432/db?sslmode=require&default_query_exec_mode=simple_protocol",
			want: "postgresql://u:p@host:5432/db?sslmode=require&default_query_exec_mode=simple_protocol",
		},
		{
			name: "trims pasted newline",
			in:   "postgresql://u:p@host:5432/db?sslmode=require\n",
			want: "postgresql://u:p@host:5432/db?default_query_exec_mode=exec&sslmode=require",
		},
		{
			name: "unparseable left untouched",
			in:   "not a url",
			want: "not a url",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := poolerSafeDSN(tc.in); got != tc.want {
				t.Fatalf("poolerSafeDSN(%q) = %q, want %q", tc.in, got, tc.want)
			}
		})
	}
}
