// Explicitly authorized mouse movement only. --self-check never posts input.
#include <ApplicationServices/ApplicationServices.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDLib.h>
#include <IOKit/hidsystem/IOHIDShared.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>
#include <stdatomic.h>
#include <mach/mach_time.h>

// A bounded filter changes only the timestamp of scripted horizontal steps.
// It reproduces the raw-Mach representation observed from the physical device.
static atomic_int activeDX=0, stampedEvents=0, tapReady=0;
static atomic_bool sampling=false, stopSampling=false;
static CFMachPortRef stampTap;
static CFRunLoopRef stampLoop;
static double sampleEdge, sampleStartY, sampleTargetY, maxSampleError, maxBadRunMS;
static int sampleCount, badSamples;
static CGPoint position(void);
static CGEventRef stamp(CGEventTapProxy proxy,CGEventType type,CGEventRef event,void *context) {
    int dx=atomic_load(&activeDX);
    if(type==kCGEventMouseMoved && dx &&
       CGEventGetDoubleValueField(event,kCGMouseEventDeltaX)==dx &&
       CGEventGetDoubleValueField(event,kCGMouseEventDeltaY)==0) {
        CGEventSetTimestamp(event,mach_absolute_time());atomic_fetch_add(&stampedEvents,1);
    }
    return event;
}
static void *stampThread(void *unused) {
    stampTap=CGEventTapCreate(kCGHIDEventTap,kCGHeadInsertEventTap,kCGEventTapOptionDefault,
                            1ULL<<kCGEventMouseMoved,stamp,NULL);
    if(!stampTap){atomic_store(&tapReady,-1);return NULL;}
    stampLoop=CFRunLoopGetCurrent();CFRetain(stampLoop);
    CFRunLoopSourceRef source=CFMachPortCreateRunLoopSource(NULL,stampTap,0);
    CFRunLoopAddSource(stampLoop,source,kCFRunLoopCommonModes);
    atomic_store(&tapReady,1);CFRunLoopRun();
    CFMachPortInvalidate(stampTap);CFRelease(stampTap);CFRelease(source);CFRelease(stampLoop);return NULL;
}
static void *sampleThread(void *unused) {
    mach_timebase_info_data_t timebase;mach_timebase_info(&timebase);
    double scale=(double)timebase.numer/timebase.denom/1e6;
    uint64_t badStart=0;
    while(!atomic_load(&stopSampling)) {
        if(atomic_load(&sampling)) {
            CGPoint p=position();uint64_t now=mach_absolute_time();
            double expected=p.x<sampleEdge?sampleStartY:sampleTargetY;
            double error=fabs(p.y-expected);sampleCount++;maxSampleError=fmax(maxSampleError,error);
            if(error>1) {
                badSamples++;if(!badStart)badStart=now;
                maxBadRunMS=fmax(maxBadRunMS,(now-badStart)*scale);
            } else badStart=0;
        } else badStart=0;
        usleep(1000);
    }
    return NULL;
}

typedef struct {
    int stalls, backtracks, unexpectedY, crossings, postErrors;
    bool startValid, native;
    double startY, expectedY, landingY, endY, restoreError;
} Result;
static bool passed(Result r) {
    return r.startValid && !r.stalls && !r.backtracks && !r.unexpectedY && !r.postErrors &&
        r.crossings == 2 && isfinite(r.landingY) && fabs(r.landingY-r.expectedY) <= 1 &&
        (r.native || fabs(r.expectedY-r.startY) > 2) &&
        fabs(r.endY-r.startY) < 2 && r.restoreError <= 1;
}
static int selfCheck(void) {
    Result r={.startValid=true,.startY=346,.expectedY=430,.landingY=430,.endY=346,.crossings=2};
    if(!passed(r)) return 1;
    r.landingY=346; if(passed(r)) return 1; // Native crossing cannot pass correction acceptance.
    r.landingY=430;r.endY=430;if(passed(r))return 1; // Engine disabled after the first crossing.
    r.endY=346;r.crossings=0;if(passed(r))return 1;
    r.crossings=2;r.unexpectedY=1;if(passed(r))return 1;
    r.unexpectedY=0;r.startValid=false;if(passed(r))return 1;
    r.startValid=true;r.restoreError=12;if(passed(r))return 1;
    r.restoreError=0;r.native=true;r.expectedY=346;r.landingY=346;if(!passed(r))return 1;
    puts("Crossing acceptance self-check: PASS (8 cases; no pointer movement)");return 0;
}
static CGPoint position(void) { CGEventRef e=CGEventCreate(NULL);CGPoint p=CGEventGetLocation(e);CFRelease(e);return p; }
static kern_return_t place(io_connect_t c,CGPoint p) {
    NXEventData e={0};return IOHIDPostEvent(c,NX_MOUSEMOVED,(IOGPoint){lround(p.x),lround(p.y)},&e,kNXEventDataVersion,0,kIOHIDSetCursorPosition);
}
int main(int argc,char **argv) {
    if(argc==2&&!strcmp(argv[1],"--self-check"))return selfCheck();
    bool authorized=false,native=false,machTimestamps=false;double expected=NAN;
    int intervalUs=25000;double maxPostMS=0;
    mach_timebase_info_data_t timebase;mach_timebase_info(&timebase);
    double timeScale=(double)timebase.numer/timebase.denom/1e6;
    for(int i=1;i<argc;i++) {
        if(!strcmp(argv[i],"--move-pointer"))authorized=true;
        else if(!strcmp(argv[i],"--native"))native=true;
        else if(!strcmp(argv[i],"--mach-timestamps"))machTimestamps=true;
        else if(!strcmp(argv[i],"--interval-us")&&i+1<argc) {
            intervalUs=atoi(argv[++i]);if(intervalUs<1000||intervalUs>25000)return 2;
        }
        else if(!strcmp(argv[i],"--expected-y")&&i+1<argc) {
            char *end;expected=strtod(argv[++i],&end);if(*end||!isfinite(expected))return 2;
        } else return 2;
    }
    if(!authorized||!isfinite(expected)) {puts("Require --move-pointer --expected-y NUMBER; --native is only for the baseline.");return 2;}
    if(IOHIDCheckAccess(kIOHIDRequestTypePostEvent)!=kIOHIDAccessTypeGranted)return 2;
    CGRect main=CGDisplayBounds(CGMainDisplayID());double edge=CGRectGetMaxX(main);
    CGPoint requested=CGPointMake(edge-60,lround(CGRectGetMinY(main)+CGRectGetHeight(main)*.3));
    if(!native&&fabs(expected-requested.y)<=2) {puts("Fixture must distinguish corrected and native landing heights.");return 2;}
    io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("IOHIDSystem"));
    io_connect_t c=0;if(!s)return 2;
    kern_return_t error=IOServiceOpen(s,mach_task_self(),kIOHIDParamConnectType,&c);IOObjectRelease(s);if(error)return 2;
    pthread_t stampWorker,sampleWorker;
    if(machTimestamps) {
        if(pthread_create(&stampWorker,NULL,stampThread,NULL))return 2;
        for(int i=0;i<100 && !atomic_load(&tapReady);i++)usleep(1000);
        if(atomic_load(&tapReady)!=1){IOServiceClose(c);return 2;}
    }
    sampleEdge=edge;sampleStartY=requested.y;sampleTargetY=expected;
    if(pthread_create(&sampleWorker,NULL,sampleThread,NULL))return 2;
    CGPoint original=position();Result r={.native=native,.expectedY=expected,.landingY=NAN};
    // Repeat inside the target screen: the first setup event may itself cross a boundary.
    for(int i=0;i<2;i++){if(place(c,requested))r.postErrors++;usleep(80000);}
    CGPoint start=position();r.startY=start.y;r.startValid=hypot(start.x-requested.x,start.y-requested.y)<1;
    atomic_store(&sampling,true);
    if(r.startValid&&!r.postErrors)for(int leg=0;leg<2;leg++) {
        int dx=leg==0?12:-12;atomic_store(&activeDX,dx);
        for(int i=0;i<40;i++) {
            CGPoint before=position();NXEventData e={0};e.mouseMove.dx=dx;
            uint64_t postedAt=mach_absolute_time();
            if(IOHIDPostEvent(c,NX_MOUSEMOVED,(IOGPoint){dx,0},&e,kNXEventDataVersion,0,kIOHIDSetRelativeCursorPosition))r.postErrors++;
            maxPostMS=fmax(maxPostMS,(mach_absolute_time()-postedAt)*timeScale);
            usleep(intervalUs);CGPoint after=position();
            bool crossed=(before.x<edge)!=(after.x<edge);
            if(crossed){r.crossings++;if(leg==0&&isnan(r.landingY))r.landingY=after.y;}
            if((after.x-before.x)*dx<-.5)r.backtracks++;
            if(fabs(after.x-before.x)<.5)r.stalls++;
            if(!crossed&&fabs(after.y-before.y)>1)r.unexpectedY++;
            fprintf(stderr,"%d:%02d %.1f,%.1f -> %.1f,%.1f%s\n",leg,i,before.x,before.y,after.x,after.y,crossed?" crossing":"");
        }
    }
    atomic_store(&sampling,false);atomic_store(&activeDX,0);
    atomic_store(&stopSampling,true);pthread_join(sampleWorker,NULL);
    if(machTimestamps){CFRunLoopStop(stampLoop);pthread_join(stampWorker,NULL);}
    r.endY=position().y;
    for(int i=0;i<2;i++){if(place(c,original))r.postErrors++;usleep(80000);}
    CGPoint restored=position();r.restoreError=hypot(restored.x-original.x,restored.y-original.y);IOServiceClose(c);
    printf("{\"mode\":\"%s\",\"intervalUs\":%d,\"maxPostMS\":%.3f,\"startValid\":%s,\"stalls\":%d,\"backtracks\":%d,\"unexpectedYChanges\":%d,\"crossings\":%d,\"postErrors\":%d,\"expectedLandingY\":%.3f,\"observedLandingY\":",native?"native":"corrected",intervalUs,maxPostMS,r.startValid?"true":"false",r.stalls,r.backtracks,r.unexpectedY,r.crossings,r.postErrors,expected);
    if(isfinite(r.landingY))printf("%.3f",r.landingY);else printf("null");
    bool success=passed(r)&&(!machTimestamps||atomic_load(&stampedEvents)>=75)&&maxBadRunMS<8;
    printf(",\"returnYError\":%.3f,\"restoreError\":%.3f,\"timestampMode\":\"%s\",\"stampedEvents\":%d,\"highRateSamples\":%d,\"misalignedSamples\":%d,\"maxSampleError\":%.3f,\"maxMisalignmentMS\":%.3f,\"passed\":%s}\n",fabs(r.endY-r.startY),r.restoreError,machTimestamps?"mach":"native",atomic_load(&stampedEvents),sampleCount,badSamples,maxSampleError,maxBadRunMS,success?"true":"false");
    return success?0:1;
}
