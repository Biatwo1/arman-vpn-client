//go:build darwin && !ios

package mobile

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

// Run the Darwin packet engine with the configuration the phone actually uses.
func TestDarwinMappedDNS(t *testing.T) {
	library := os.Getenv("ARMAN_HEV_TEST_LIBRARY")
	if library == "" {
		t.Skip("HEV Darwin build required")
	}
	config, err := tun2socksConfig(1500, "127.0.0.1:10800", "test", "test")
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "tun.yml")
	if err := os.WriteFile(path, []byte(config), 0600); err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command("python3", "../../iphone/test_packet.py", library, path)
	if output, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v\n%s", err, output)
	} else {
		t.Log(string(output))
	}
}
