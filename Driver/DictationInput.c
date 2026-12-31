// One fixed-format, input-only AudioServerPlugIn. PCM enters via a HAL property.
// This component has no Bluetooth, file, socket or application dependencies.
#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CFPlugInCOM.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include "Buffer.h"

enum { Plugin = kAudioObjectPlugInObject, Device = 2, Stream = 3, Period = 16384 };
typedef AudioServerPlugInDriverRef Driver;
typedef const AudioObjectPropertyAddress *Address;
static AudioServerPlugInDriverInterface table;
static AudioServerPlugInDriverInterface *instance = &table;
static _Atomic UInt32 references = 1, clients;
static _Atomic UInt64 anchor, seed;
static double ticksPerFrame;
static pthread_mutex_t producer = PTHREAD_MUTEX_INITIALIZER;
// HAL supplies the caller PID, never a client-controlled packet field.
// Serialize writers. A dead producer cannot keep its lease indefinitely.
static pid_t writer;
static uint64_t acceptAfter, lastWrite, maxAge, lease, maxGap;
static VMQueue queue;
static atomic_flag rendering = ATOMIC_FLAG_INIT;
static struct {
    Float64 time;
    UInt32 count;
    float samples[MaxRender];
} lastRead;

static ULONG retain(void *driver) {
    return atomic_fetch_add(&references, 1) + 1;
}
static ULONG release(void *driver) {
    UInt32 value = atomic_load(&references);
    while (value > 1 && !atomic_compare_exchange_weak(&references, &value, value - 1)) {
    }
    return value > 1 ? value - 1 : 1;
}

__attribute__((visibility("default"))) void *CreateDictationInput(CFAllocatorRef allocator, CFUUIDRef type) {
    if (!type || !CFEqual(type, kAudioServerPlugInTypeUUID)) return NULL;
    retain(&instance);
    return &instance;
}

static HRESULT query(void *driver, REFIID iid, LPVOID *out) {
    if (!out) return E_POINTER;
    *out = NULL;
    CFUUIDRef id = CFUUIDCreateFromUUIDBytes(NULL, iid);
    bool match = CFEqual(id, IUnknownUUID) || CFEqual(id, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(id);
    if (!match) return E_NOINTERFACE;
    *out = &instance;
    retain(driver);
    return S_OK;
}

static OSStatus initialize(Driver d, AudioServerPlugInHostRef host) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    ticksPerFrame = 1e9 * base.denom / base.numer / VM_RATE;
    maxAge = (uint64_t)(ticksPerFrame * VM_RATE * .15);
    lease = (uint64_t)(ticksPerFrame * VM_RATE * .5);
    maxGap = (uint64_t)(ticksPerFrame * VM_RATE * VM_STREAM_GAP_MS / 1000);
    atomic_store(&anchor, mach_absolute_time());
    return noErr;
}

static OSStatus create(Driver d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *client,
                       AudioObjectID *out) {
    return kAudioHardwareUnsupportedOperationError;
}
static OSStatus destroy(Driver d, AudioObjectID obj) {
    return kAudioHardwareUnsupportedOperationError;
}
static OSStatus client(Driver d, AudioObjectID obj, const AudioServerPlugInClientInfo *info) {
    return obj == Device ? noErr : kAudioHardwareBadObjectError;
}
static OSStatus change(Driver d, AudioObjectID obj, UInt64 action, void *details) {
    return kAudioHardwareUnsupportedOperationError;
}

// Use the same description for existence, size and data, including empty lists.
static OSStatus describe(AudioObjectID obj, Address addr, UInt32 qualifierSize, const void *qualifier,
                         UInt32 capacity, UInt32 *actual, void *out) {
    if (!addr || !actual) return kAudioHardwareIllegalOperationError;
    *actual = 0;
    if (obj < Plugin || obj > Stream) return kAudioHardwareBadObjectError;
    if (addr->mElement != kAudioObjectPropertyElementMain) return kAudioHardwareUnknownPropertyError;
    bool input = addr->mScope == kAudioObjectPropertyScopeInput;
    bool output = addr->mScope == kAudioObjectPropertyScopeOutput;
    if (addr->mScope != kAudioObjectPropertyScopeGlobal && (obj != Device || !(input || output)))
        return kAudioHardwareUnknownPropertyError;
#define VALUE(type, expression)                                                                                   \
    do {                                                                                                          \
        if (out) {                                                                                                \
            if (capacity < sizeof(type)) return kAudioHardwareBadPropertySizeError;                               \
            type tmp = (expression);                                                                              \
            memcpy(out, &tmp, sizeof(tmp));                                                                       \
        }                                                                                                         \
        *actual = sizeof(type);                                                                                   \
        return noErr;                                                                                             \
    } while (0)
#define NUMBER(x) VALUE(UInt32, x)
#define STRING(x) VALUE(CFStringRef, (CFStringRef)CFRetain(CFSTR(x)))

    const AudioObjectPropertySelector s = addr->mSelector;
    switch (s) {
        case kAudioObjectPropertyBaseClass:
            NUMBER(kAudioObjectClassID);
        case kAudioObjectPropertyClass:
            NUMBER(obj == Plugin   ? kAudioPlugInClassID
                   : obj == Device ? kAudioDeviceClassID
                                   : kAudioStreamClassID);
        case kAudioObjectPropertyOwner:
            NUMBER(obj == Plugin ? kAudioObjectUnknown : obj - 1);
        case kAudioObjectPropertyManufacturer:
            STRING("");
        case kAudioObjectPropertyName:
            STRING(VM_DEVICE_NAME);
        case kAudioObjectPropertyOwnedObjects:
            if (obj == Stream || output) return noErr;
            if (qualifierSize) {
                if (!qualifier || qualifierSize % sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                bool matches = false;
                for (UInt32 i = 0; i < qualifierSize / sizeof(AudioClassID); ++i) {
                    AudioClassID requested;
                    memcpy(&requested, (const UInt8 *)qualifier + i * sizeof(AudioClassID), sizeof(requested));
                    if (requested == kAudioObjectClassID ||
                        requested == (obj == Plugin ? kAudioDeviceClassID : kAudioStreamClassID)) {
                        matches = true;
                        break;
                    }
                }
                if (!matches) return noErr;
            }
            NUMBER(obj + 1);
    }
    if (obj == Plugin) {
        switch (s) {
            case kAudioPlugInPropertyBundleID:
                STRING("io.github.ming231x.mini2lab.input");
            case kAudioPlugInPropertyResourceBundle:
                STRING("");
            case kAudioPlugInPropertyDeviceList:
                NUMBER(Device);
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                CFStringRef uid = NULL;
                if (out) {
                    if (qualifierSize != sizeof(uid) || !qualifier) return kAudioHardwareBadPropertySizeError;
                    memcpy(&uid, qualifier, sizeof(uid));
                }
                NUMBER(uid && CFEqual(uid, CFSTR(VM_DEVICE_UID)) ? Device : kAudioObjectUnknown);
            }
        }
    }
    if (obj == Device) {
        const AudioValueRange rate = {VM_RATE, VM_RATE};
        const AudioServerPlugInCustomPropertyInfo properties[] = {
            {VM_PCM, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList,
             kAudioServerPlugInCustomPropertyDataTypeNone},
            {VM_VERSION, kAudioServerPlugInCustomPropertyDataTypeCFString,
             kAudioServerPlugInCustomPropertyDataTypeNone}};
        switch (s) {
            case kAudioDevicePropertyDeviceUID:
                STRING(VM_DEVICE_UID);
            case kAudioDevicePropertyModelUID:
                STRING("io.github.ming231x.mini2lab.mono");
            case kAudioDevicePropertyTransportType:
                NUMBER(kAudioDeviceTransportTypeVirtual);
            case kAudioDevicePropertyRelatedDevices:
                NUMBER(Device);
            case kAudioDevicePropertyClockDomain:
                NUMBER(0);
            case kAudioDevicePropertyDeviceIsAlive:
                NUMBER(1);
            case kAudioDevicePropertyDeviceIsRunning:
                NUMBER(atomic_load(&clients) > 0);
            // A selectable input for explicit clients, never a system default.
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                NUMBER(0);
            case kAudioDevicePropertyLatency:
                NUMBER(input ? Prime : 0);
            case kAudioDevicePropertySafetyOffset:
                NUMBER(0);
            case kAudioDevicePropertyStreams:
                if (output) return noErr;
                NUMBER(Stream);
            case kAudioObjectPropertyControlList:
                return noErr;
            case kAudioDevicePropertyNominalSampleRate:
                VALUE(Float64, VM_RATE);
            case kAudioDevicePropertyAvailableNominalSampleRates:
                VALUE(AudioValueRange, rate);
            case kAudioDevicePropertyIsHidden:
                NUMBER(0);
            case kAudioDevicePropertyZeroTimeStampPeriod:
                NUMBER(Period);
            case kAudioDevicePropertyClockIsStable:
                NUMBER(1);
            case kAudioDevicePropertyClockAlgorithm:
                NUMBER(kAudioDeviceClockAlgorithmRaw);
            case kAudioObjectPropertyCustomPropertyInfoList:
                if (input || output) return kAudioHardwareUnknownPropertyError;
                if (out) {
                    if (capacity < sizeof(properties)) return kAudioHardwareBadPropertySizeError;
                    memcpy(out, properties, sizeof(properties));
                }
                *actual = sizeof(properties);
                return noErr;
            case VM_VERSION:
                if (input || output) return kAudioHardwareUnknownPropertyError;
                STRING(VM_DRIVER_VERSION);
            case VM_PCM:
                if (input || output) return kAudioHardwareUnknownPropertyError;
                VALUE(CFDataRef, CFDataCreate(NULL, NULL, 0));
        }
    }
    if (obj == Stream) {
        const AudioStreamBasicDescription format = {.mSampleRate = VM_RATE,
                                                    .mFormatID = kAudioFormatLinearPCM,
                                                    .mFormatFlags = kAudioFormatFlagsNativeFloatPacked,
                                                    .mFramesPerPacket = 1,
                                                    .mBytesPerPacket = 4,
                                                    .mBytesPerFrame = 4,
                                                    .mChannelsPerFrame = 1,
                                                    .mBitsPerChannel = 32};
        const AudioStreamRangedDescription ranges = {format, {VM_RATE, VM_RATE}};
        switch (s) {
            case kAudioStreamPropertyDirection:
                NUMBER(1);
            case kAudioStreamPropertyTerminalType:
                NUMBER(kAudioStreamTerminalTypeMicrophone);
            case kAudioStreamPropertyStartingChannel:
                NUMBER(1);
            case kAudioStreamPropertyIsActive:
                NUMBER(1);
            case kAudioStreamPropertyLatency:
                NUMBER(0);
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                VALUE(AudioStreamBasicDescription, format);
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                VALUE(AudioStreamRangedDescription, ranges);
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

static Boolean has(Driver d, AudioObjectID obj, pid_t pid, Address addr) {
    UInt32 size;
    return describe(obj, addr, 0, NULL, 0, &size, NULL) == noErr;
}
static OSStatus settable(Driver d, AudioObjectID obj, pid_t pid, Address addr, Boolean *out) {
    if (!out) return kAudioHardwareIllegalOperationError;
    if (!has(d, obj, pid, addr)) return kAudioHardwareUnknownPropertyError;
    *out = obj == Device && addr->mSelector == VM_PCM && addr->mScope == kAudioObjectPropertyScopeGlobal;
    return noErr;
}
static OSStatus sizeOf(Driver d, AudioObjectID obj, pid_t pid, Address addr, UInt32 qn, const void *q,
                       UInt32 *out) {
    return describe(obj, addr, qn, q, 0, out, NULL);
}
static OSStatus get(Driver d, AudioObjectID obj, pid_t pid, Address addr, UInt32 qn, const void *q,
                    UInt32 capacity, UInt32 *size, void *out) {
    if (!out && capacity) return kAudioHardwareIllegalOperationError;
    return describe(obj, addr, qn, q, capacity, size, out);
}
static OSStatus set(Driver d, AudioObjectID obj, pid_t pid, Address addr, UInt32 qn, const void *q, UInt32 size,
                    const void *in) {
    Boolean allowed = false;
    if (settable(d, obj, pid, addr, &allowed) != noErr || !allowed) return kAudioHardwareIllegalOperationError;
    if (pid <= 0 || qn || q) return kAudioHardwareIllegalOperationError;
    CFDataRef packet;
    if (!in || size != sizeof(packet)) return kAudioHardwareBadPropertySizeError;
    memcpy(&packet, in, sizeof(packet));
    if (!packet || CFGetTypeID(packet) != CFDataGetTypeID()) return kAudioHardwareIllegalOperationError;
    uint64_t timestamp;
    CFIndex n = CFDataGetLength(packet) - (CFIndex)sizeof(timestamp);
    if (n < 0 || n % sizeof(float) || n > VM_MAX_SAMPLES * (CFIndex)sizeof(float))
        return kAudioHardwareBadPropertySizeError;
    const UInt8 *bytes = CFDataGetBytePtr(packet);
    memcpy(&timestamp, bytes, sizeof(timestamp));
    pthread_mutex_lock(&producer);
    // A packet queued before a stop/start or a source change must never
    // cross that boundary, even when the HAL property write arrived late.
    const uint64_t now = mach_absolute_time();
    OSStatus result = noErr;
    // A delayed same-writer flush still separates sources. Expiring that
    // fence like speech would splice an old partial burst into a new stream.
    const bool ownFlush = !n && pid == writer;
    if (atomic_load(&clients) && timestamp >= acceptAfter && timestamp <= now &&
        (ownFlush || now - timestamp <= maxAge)) {
        if (writer && writer != pid && now - lastWrite <= lease) {
            result = kAudioHardwareIllegalOperationError;
        } else {
            // Do not splice a partially primed queue across an expired lease.
            if (n && writer && (writer != pid || now - lastWrite > lease)) flush(&queue);
            writer = pid;
            lastWrite = now;
            acceptAfter = timestamp;
            if (!n) {
                flush(&queue);
            } else {
                push(&queue, bytes + sizeof(timestamp), (size_t)n / sizeof(float), timestamp, maxGap);
            }
        }
    }
    pthread_mutex_unlock(&producer);
    return result;
}

static OSStatus start(Driver d, AudioObjectID obj, UInt32 clientID) {
    if (obj != Device) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&producer);
    if (atomic_load(&clients) == 0) {
        flush(&queue);
        writer = 0;
        acceptAfter = mach_absolute_time();
        atomic_store(&anchor, acceptAfter);
        atomic_fetch_add(&seed, 1);
    }
    if (atomic_load(&clients) == UINT32_MAX) {
        pthread_mutex_unlock(&producer);
        return kAudioHardwareIllegalOperationError;
    }
    atomic_fetch_add(&clients, 1);
    pthread_mutex_unlock(&producer);
    return noErr;
}
static OSStatus stop(Driver d, AudioObjectID obj, UInt32 clientID) {
    if (obj != Device) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&producer);
    if (atomic_load(&clients) && atomic_fetch_sub(&clients, 1) == 1) flush(&queue);
    pthread_mutex_unlock(&producer);
    return noErr;
}
static OSStatus clockStamp(Driver d, AudioObjectID obj, UInt32 clientID, Float64 *sample, UInt64 *host,
                           UInt64 *generation) {
    if (obj != Device || !sample || !host || !generation || ticksPerFrame <= 0)
        return kAudioHardwareIllegalOperationError;
    UInt64 origin = atomic_load(&anchor);
    UInt64 cycles = (UInt64)((mach_absolute_time() - origin) / (ticksPerFrame * Period));
    *sample = (Float64)(cycles * Period);
    *host = origin + (UInt64)(*sample * ticksPerFrame);
    *generation = atomic_load(&seed);
    return noErr;
}
static OSStatus supports(Driver d, AudioObjectID obj, UInt32 clientID, UInt32 op, Boolean *perform,
                         Boolean *inPlace) {
    if (obj != Device || !perform || !inPlace) return kAudioHardwareIllegalOperationError;
    *perform = op == kAudioServerPlugInIOOperationReadInput;
    *inPlace = true;
    return noErr;
}
static OSStatus boundary(Driver d, AudioObjectID obj, UInt32 clientID, UInt32 op, UInt32 frames,
                         const AudioServerPlugInIOCycleInfo *info) {
    return noErr;
}
static OSStatus run(Driver d, AudioObjectID obj, AudioObjectID stream, UInt32 clientID, UInt32 op, UInt32 frames,
                    const AudioServerPlugInIOCycleInfo *info, void *buffer, void *aux) {
    if (obj != Device || stream != Stream) return kAudioHardwareBadObjectError;
    if (op != kAudioServerPlugInIOOperationReadInput || !buffer) return kAudioHardwareIllegalOperationError;
    if (frames > MaxRender) return kAudioHardwareBadPropertySizeError;
    // Never wait in the IO callback. Protect the read cursor even if the
    // host re-enters during a device reconfiguration.
    if (atomic_flag_test_and_set_explicit(&rendering, memory_order_acquire)) {
        memset(buffer, 0, frames * sizeof(float));
        return noErr;
    }
    // Repeated pulls for the same device time must not consume the next block.
    bool timed = info && (info->mInputTime.mFlags & kAudioTimeStampSampleTimeValid);
    if (timed && lastRead.count == frames && lastRead.time == info->mInputTime.mSampleTime &&
        queue.observedEpoch == atomic_load(&queue.epoch)) {
        memcpy(buffer, lastRead.samples, frames * sizeof(float));
    } else {
        pull(&queue, buffer, frames);
        lastRead.count = timed ? frames : 0;
        if (timed) {
            lastRead.time = info->mInputTime.mSampleTime;
            memcpy(lastRead.samples, buffer, frames * sizeof(float));
        }
    }
    // A handover can also race a shared, cached read after its initial check.
    if (queue.observedEpoch != atomic_load_explicit(&queue.epoch, memory_order_acquire)) {
        lastRead.count = 0;
        memset(buffer, 0, frames * sizeof(float));
    }
    atomic_flag_clear_explicit(&rendering, memory_order_release);
    return noErr;
}
static AudioServerPlugInDriverInterface table = {.QueryInterface = query,
                                                 .AddRef = retain,
                                                 .Release = release,
                                                 .Initialize = initialize,
                                                 .CreateDevice = create,
                                                 .DestroyDevice = destroy,
                                                 .AddDeviceClient = client,
                                                 .RemoveDeviceClient = client,
                                                 .PerformDeviceConfigurationChange = change,
                                                 .AbortDeviceConfigurationChange = change,
                                                 .HasProperty = has,
                                                 .IsPropertySettable = settable,
                                                 .GetPropertyDataSize = sizeOf,
                                                 .GetPropertyData = get,
                                                 .SetPropertyData = set,
                                                 .StartIO = start,
                                                 .StopIO = stop,
                                                 .GetZeroTimeStamp = clockStamp,
                                                 .WillDoIOOperation = supports,
                                                 .BeginIOOperation = boundary,
                                                 .DoIOOperation = run,
                                                 .EndIOOperation = boundary};
