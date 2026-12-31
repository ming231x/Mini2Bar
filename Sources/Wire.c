// Read the specific installed input through Core Audio. No fallback to the default device.
#include "Wire.h"
#include "MicAudio.h"
#include <CoreAudio/AudioHardware.h>
#include <stdatomic.h>
#include <math.h>
static const AudioObjectID systemObject=kAudioObjectSystemObject;
static int readProp(AudioObjectID d,UInt32 sel,UInt32 scope,void *out,UInt32 len){
    AudioObjectPropertyAddress a={sel,scope,0};
    UInt32 n=len;
    return !AudioObjectGetPropertyData(d,&a,0,NULL,&n,out) && n==len;
}
uint32_t CheckVirtual(void){
    const UInt32 g=kAudioObjectPropertyScopeGlobal;
    AudioObjectPropertyAddress query={kAudioHardwarePropertyTranslateUIDToDevice,g,0};
    CFStringRef uid=CFSTR(VM_DEVICE_UID);
    UInt32 d=0,size=sizeof(d),type=0;
    if(AudioObjectGetPropertyData(systemObject,&query,sizeof(uid),&uid,&size,&d) || !d) return 0;
    if(!readProp(d,kAudioDevicePropertyTransportType,g,&type,4) || type!=kAudioDeviceTransportTypeVirtual) return 0;
    CFStringRef name=NULL;
    if(!readProp(d,kAudioObjectPropertyName,g,&name,sizeof(name)) || !name) return 0;
    int named=CFEqual(name,CFSTR(VM_DEVICE_NAME));
    CFRelease(name);
    if(!named) return 0;
    AudioStreamBasicDescription fmt={0};
    if(!readProp(d,kAudioDevicePropertyStreamFormat,kAudioObjectPropertyScopeInput,&fmt,sizeof(fmt))
        || fmt.mFormatID!=kAudioFormatLinearPCM || !(fmt.mFormatFlags&kAudioFormatFlagIsFloat)
        || fmt.mBitsPerChannel!=32 || fmt.mChannelsPerFrame!=1 || fmt.mSampleRate!=48000) return 0;
    AudioObjectPropertyAddress data={VM_PCM,g,0};
    Boolean settable=false;
    if(AudioObjectIsPropertySettable(d,&data,&settable) || !settable) return 0;
    return d;
}
#include <mach/mach_time.h>
#include <pthread.h>
#include <unistd.h>
#include <string.h>
static VMCodec *codec;
static AudioObjectID target;
static pthread_mutex_t mu=PTHREAD_MUTEX_INITIALIZER;
static LabStats stats;
static uint64_t since;
int LabStart(uint32_t device) {
    if (!device || CheckVirtual()!=device) return 0;
    pthread_mutex_lock(&mu);
    if (!codec) {
        target=device;
        memset(&stats,0,sizeof(stats));
        codec=VMCodecCreate();
        since=mach_absolute_time();
    }
    int started=codec!=NULL;
    pthread_mutex_unlock(&mu);
    return started;
}
void LabDecode(const uint8_t *payload,uint64_t stamp) {
    pthread_mutex_lock(&mu);
    if(codec && stamp>=since) {
        float pcm[VM_SAMPLES]={0};
        int rc=VMDecode(codec,payload,pcm);
        double power=0;
        for(int i=0;i<VM_SAMPLES;i++)power+=(double)pcm[i]*pcm[i];
        if(rc<0 || !isfinite(power)){stats.invalid++; VMCodecReset(codec);}
        else {
            if(rc)stats.concealed++;else stats.ok++;
            stats.inputPower+=power;
            if(VMDeliver(target,stamp,pcm,VM_SAMPLES))stats.submitErrors++;
        }
    }
    pthread_mutex_unlock(&mu);
}
LabStats LabSnapshot(void){
    pthread_mutex_lock(&mu);
    LabStats result=stats;
    memset(&stats,0,sizeof(stats));
    pthread_mutex_unlock(&mu);
    return result;
}
void LabStop(void){
    pthread_mutex_lock(&mu);
    if(codec){
        VMDeliver(target,mach_absolute_time(),NULL,0);
        VMCodecDestroy(codec);
        codec=NULL;target=0;
    }
    pthread_mutex_unlock(&mu);
}
