// Command mhmcore builds the embeddable c-shared MiniHomeMusic core used by
// the Flutter client. All business logic lives in the existing server packages;
// this file only exposes a minimal C ABI.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"sync"
	"unsafe"

	"minihomemusic/internal/localcore"
)

var (
	core        localcore.Manager
	coreMu      sync.Mutex
	lastErrText string
	lastErrC    *C.char
	lastLogC    *C.char
)

func setErr(err error) C.int {
	coreMu.Lock()
	defer coreMu.Unlock()
	if lastErrC != nil {
		C.free(unsafe.Pointer(lastErrC))
		lastErrC = nil
	}
	if err == nil {
		lastErrText = ""
		return 0
	}
	lastErrText = err.Error()
	lastErrC = C.CString(lastErrText)
	return -1
}

//export mhm_start
func mhm_start(optionsJSON *C.char) C.int {
	if optionsJSON == nil {
		return setErr(helperError("缺少启动参数"))
	}
	var opts localcore.Options
	if err := json.Unmarshal([]byte(C.GoString(optionsJSON)), &opts); err != nil {
		return setErr(helperError("解析启动参数失败: " + err.Error()))
	}
	port, err := core.Start(opts)
	if err != nil {
		return setErr(err)
	}
	_ = setErr(nil)
	return C.int(port)
}

//export mhm_stop
func mhm_stop() C.int {
	if err := core.Stop(); err != nil {
		return setErr(err)
	}
	return setErr(nil)
}

//export mhm_last_error
func mhm_last_error() *C.char {
	coreMu.Lock()
	defer coreMu.Unlock()
	if lastErrC == nil {
		return C.CString("")
	}
	return lastErrC
}

//export mhm_logs
func mhm_logs() *C.char {
	text := core.Logs()
	coreMu.Lock()
	defer coreMu.Unlock()
	if lastLogC != nil {
		C.free(unsafe.Pointer(lastLogC))
		lastLogC = nil
	}
	lastLogC = C.CString(text)
	return lastLogC
}

type helperError string

func (e helperError) Error() string { return string(e) }

func main() {}
