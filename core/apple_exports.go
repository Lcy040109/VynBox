//go:build vynapple && with_gvisor && cgo

package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"sync"
	"unsafe"
)

var active struct {
	sync.RWMutex
	dev *appleDevice
}

//export VBParse
func VBParse(input *C.char) (result *C.char) {
	defer func() {
		if recover() != nil {
			result = nil
		}
	}()
	if input == nil {
		return nil
	}
	raw := C.GoString(input)
	if len(raw) > 512*1024 {
		return nil
	}
	list, err := convertShareLinks(invisibleChars.Replace(raw))
	if err != nil || len(list) > 256 {
		return nil
	}
	for _, p := range list {
		if !ensureNodeName(p) {
			return nil
		}
	}
	data, err := json.Marshal(list)
	if err != nil {
		return nil
	}
	return C.CString(string(data))
}

//export VBProbe
func VBProbe(input *C.char) (result C.int) {
	defer func() {
		if recover() != nil {
			result = 0
		}
	}()
	if input == nil {
		return 0
	}
	elapsed, err := checkPath([]byte(C.GoString(input)), "https://www.gstatic.com/generate_204", nil)
	if err != nil {
		return 0
	}
	return C.int(elapsed)
}

//export VBCheck
func VBCheck(input *C.char) (result C.int) {
	defer func() {
		if recover() != nil {
			result = 0
		}
	}()
	if input == nil {
		return 0
	}
	if _, err := prepare([]byte(C.GoString(input))); err != nil {
		return 0
	}
	return 1
}

//export VBStart
func VBStart(input *C.char) (result C.int) {
	active.Lock()
	defer active.Unlock()
	defer func() {
		if recover() != nil {
			result = 0
		}
	}()
	if input == nil || active.dev != nil {
		return 0
	}
	d, err := openFlow([]byte(C.GoString(input)))
	if err != nil {
		return 0
	}
	active.dev = d
	return 1
}

//export VBStop
func VBStop() {
	active.Lock()
	defer active.Unlock()
	if active.dev != nil {
		active.dev.Close()
		active.dev = nil
	}
}

//export VBInput
func VBInput(ptr unsafe.Pointer, n C.int) C.int {
	if ptr == nil || n < 20 || n > 1280 {
		return 0
	}
	active.RLock()
	defer active.RUnlock()
	if active.dev == nil || !active.dev.input(C.GoBytes(ptr, n)) {
		return 0
	}
	return 1
}

//export VBOutput
func VBOutput(ptr unsafe.Pointer, n C.int) C.int {
	active.RLock()
	d := active.dev
	active.RUnlock()
	if d == nil || ptr == nil || n < 1280 || n > 65535 {
		return 0
	}
	data := d.output()
	if len(data) > int(n) {
		return 0
	}
	return C.int(copy(unsafe.Slice((*byte)(ptr), int(n)), data))
}
func main() {}
