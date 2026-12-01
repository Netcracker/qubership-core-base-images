package main

import (
	"crypto/x509"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
)

func main() {
	url := os.Getenv("URL")
	if url == "" {
		log.Fatalf("Missing mandatory URL environment variable")
	}
	expectUntrusted := os.Getenv("EXPECT_UNTRUSTED") == "1"

	log.Printf("Connecting to %s", url)
	resp, err := http.Get(url)
	if err != nil {
		var unknownAuthority x509.UnknownAuthorityError
		if expectUntrusted && errors.As(err, &unknownAuthority) {
			fmt.Println("Rejected as expected:", err)
			return
		}
		log.Fatalf("TLS connection failed: %v", err)
	}
	defer resp.Body.Close()
	if expectUntrusted {
		log.Fatalf("HTTPS succeeded, while the CA must not be trusted")
	}

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		log.Fatalf("unexpected status: %s", resp.Status)
	}

	fmt.Println("Connection OK")
}
