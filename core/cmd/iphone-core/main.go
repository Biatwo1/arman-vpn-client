//go:build ios

// A small C ABI shared by the iOS host and the packet tunnel extension.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"errors"
	"os"
	"path/filepath"
	"runtime/debug"
	"sync"
	"syscall"
	"time"

	"github.com/armanlife/arman-vpn-client/core/mobile"
)

var owner struct {
	sync.Mutex
	lock *os.File
}

//export AVStart
func AVStart(directory *C.char, online C.int) *C.char {
	owner.Lock()
	defer owner.Unlock()
	if owner.lock != nil {
		if mobile.Running() {
			return nil
		}
		release()
	}
	dir := C.GoString(directory)
	f, err := os.OpenFile(filepath.Join(dir, "engine.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return C.CString(err.Error())
	}
	deadline := time.Now().Add(8 * time.Second)
	for {
		err = syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			break
		}
		if online == 0 || !errors.Is(err, syscall.EWOULDBLOCK) || time.Now().After(deadline) {
			f.Close()
			return C.CString(err.Error())
		}
		time.Sleep(100 * time.Millisecond)
	}
	owner.lock = f
	debug.SetMemoryLimit(28 << 20)
	if err := mobile.Start(dir, online != 0); err != nil {
		release()
		return C.CString(err.Error())
	}
	if online != 0 {
		mobile.Connect()
	}
	return nil
}

func release() {
	owner.lock.Close()
	owner.lock = nil
}

//export AVStop
func AVStop() {
	owner.Lock()
	defer owner.Unlock()
	if owner.lock != nil {
		mobile.Stop()
		release()
	}
}

//export AVEndpoint
func AVEndpoint() *C.char { return C.CString(mobile.DashboardAddress()) }

//export AVHealthy
func AVHealthy() C.int {
	if mobile.Running() && (mobile.IsOn() || mobile.ConnectPending()) {
		return 1
	}
	return 0
}

//export AVNetwork
func AVNetwork(online C.int) { mobile.NetworkChanged(online != 0) }

//export AVMTU
func AVMTU() C.int {
	mtu := mobile.TunMTU()
	if mtu < 1280 || mtu > 9000 {
		mtu = 1500
	}
	return C.int(mtu)
}

//export AVTunConfig
func AVTunConfig(mtu C.int, out **C.char) *C.char {
	path, err := mobile.TunConfig(int32(mtu))
	if err != nil {
		return C.CString(err.Error())
	}
	*out = C.CString(path)
	return nil
}

func main() {}
