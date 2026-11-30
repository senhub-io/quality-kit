package fixtures

import "crypto/tls"

type options struct{ Insecure bool }

func configs(cfg options) {
	// ruleid: house.insecure-skip-verify
	_ = &tls.Config{InsecureSkipVerify: true}
	// ok: house.insecure-skip-verify
	_ = &tls.Config{InsecureSkipVerify: cfg.Insecure}
}
