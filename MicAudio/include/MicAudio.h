#pragma once
#include <stdint.h>
#include <stddef.h>

// A packet begins with a mach_absolute_time timestamp captured at ingress.
// A header alone discards all buffered audio for the current source.
#define VM_DRIVER_VERSION "2.1.2"
#define VM_DEVICE_NAME "Mini2 Lab Input"
#define VM_DEVICE_UID "io.github.ming231x.mini2lab.input.v2"
enum {
    VM_PCM = 0x70636d32,
    VM_VERSION = 0x766d7672,
    VM_RATE = 48000,
    // Wire cadence inferred from first-generation captures, independent of
    // the outer RFCOMM packet size and of the HAL render quantum.
    VM_FRAME_US = 5000,
    VM_SAMPLES = VM_RATE * VM_FRAME_US / 1000000,
    VM_REPORT_FRAMES = 22,
    VM_REPORT_MS = VM_REPORT_FRAMES * VM_FRAME_US / 1000,
    VM_MAX_PLC_FRAMES = 4,
    VM_BYTES = 111,
    VM_MAX_SAMPLES = VM_SAMPLES * 16,
    VM_MAX_CAPTURE = 8192,
    // Host policy shared by the parser and HAL. A maximum capture block
    // spans about 171 ms at 48 kHz. This is not a firmware timing guarantee.
    VM_STREAM_GAP_MS = 260
};
typedef struct VMCodec VMCodec;
VMCodec *VMCodecCreate(void);
void VMCodecDestroy(VMCodec *codec);
void VMCodecReset(VMCodec *codec);
int VMDecode(VMCodec *codec, const uint8_t *payload, float *output);
#if defined(__APPLE__)
int32_t VMDeliver(uint32_t device, uint64_t timestamp, const float *samples, size_t count);
#endif
