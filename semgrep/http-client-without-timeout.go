package fixtures

import "net/http"

func clients() {
	// ruleid: house.http-client-without-timeout
	_, _ = http.Get("http://example.invalid")
	// ruleid: house.http-client-without-timeout
	c := &http.Client{}
	_ = c
	// ruleid: house.http-client-without-timeout
	_ = http.DefaultClient
	// ok: house.http-client-without-timeout
	d := &http.Client{Timeout: 5}
	_ = d
}
