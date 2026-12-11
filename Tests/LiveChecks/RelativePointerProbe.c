// Authorized integration probe: mouse movement only, no keys or buttons.
#include <ApplicationServices/ApplicationServices.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDLib.h>
#include <IOKit/hidsystem/IOHIDShared.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <math.h>
#include <stdlib.h>
#include <pthread.h>
#include <stdatomic.h>
static atomic_int pushing = 0, unexpected = 0;
static CGEventRef observe(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *ctx) {
    if (type == kCGEventMouseMoved && atomic_load(&pushing)) {
        double dx = CGEventGetDoubleValueField(event, kCGMouseEventDeltaX);
        double dy = CGEventGetDoubleValueField(event, kCGMouseEventDeltaY);
        if (dy != 0 || (dx != 0 && dx != 12)) atomic_fetch_add(&unexpected, 1);
    }
    return event;
}
static void *listen(void *unused) {
    CFMachPortRef tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, 1ULL << kCGEventMouseMoved, observe, NULL);
    if (!tap) return NULL;
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopCommonModes);
    CFRunLoopRun(); return NULL;
}
static CGPoint position(void) { CGEventRef e = CGEventCreate(NULL); CGPoint p = CGEventGetLocation(e); CFRelease(e); return p; }
static void absolute(CGEventSourceRef source, CGPoint p) {
    CGEventRef e = CGEventCreateMouseEvent(source, kCGEventMouseMoved, p, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, e); CFRelease(e); usleep(150000);
}
int main(int argc, char **argv) {
    if (argc < 2 || strcmp(argv[1], "--move-pointer")) { puts("Explicit --move-pointer authorization required."); return 2; }
    if (IOHIDCheckAccess(kIOHIDRequestTypePostEvent) != kIOHIDAccessTypeGranted) { puts("Existing event-posting permission unavailable; no request made."); return 2; }
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"));
    io_connect_t connection = 0;
    kern_return_t err = IOServiceOpen(service, mach_task_self(), kIOHIDParamConnectType, &connection);
    IOObjectRelease(service);
    if (err) { printf("IOServiceOpen failed: 0x%x\n", err); return 2; }
    pthread_t observer; pthread_create(&observer, NULL, listen, NULL);
    // --diagonal: after the corner triggers, push down-right toward the neighbor as
    // a mouse often reports it, combined (12,1) alternating with single-axis (0,1).
    // 20 steps keep the pointer inside the 48 pt band, so no sample may escape.
    bool diagonal = argc > 2 && !strcmp(argv[2], "--diagonal");
    int count = argc > 2 && !strcmp(argv[2], "--stress") ? 400 : diagonal ? 20 : 40;
    int interval = count == 400 ? 2000 : 25000;
    bool downExit = argc > 2 && !strcmp(argv[2], "--down-exit");
    CGPoint original = position(); CGRect main = CGDisplayBounds(CGMainDisplayID());
    double edge = CGRectGetMaxX(main), top = CGRectGetMinY(main);
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    CGEventSourceSetLocalEventsSuppressionInterval(source, 0);
    absolute(source, CGPointMake(edge - 120, top + 120));
    absolute(source, CGPointMake(edge - 24, top + 24)); usleep(900000);
    int escapes = 0, movedSamples = 0; double maxOutside = 0;
    atomic_store(&pushing, 1);
    for (int i = 0; i < count; i++) {
        CGPoint before = position();
        // The first push is always straight right: it is what triggers the corner.
        short dx = diagonal && i > 0 && i % 2 == 0 ? 0 : 12, dy = diagonal && i > 0 ? 1 : 0;
        NXEventData data = {0}; data.mouseMove.dx = dx; data.mouseMove.dy = dy;
        err = IOHIDPostEvent(connection, NX_MOUSEMOVED, (IOGPoint){dx,dy}, &data, kNXEventDataVersion, 0, kIOHIDSetRelativeCursorPosition);
        if (err) break;
        usleep(interval); CGPoint after = position();
        if (fabs(after.x-before.x) > 0.01) movedSamples++;
        if (!CGRectContainsPoint(main, after)) escapes++;
        maxOutside = fmax(maxOutside, after.x-edge);
    }
    atomic_store(&pushing, 0);
    CGPoint held = position();
    // Held at the main display's own edge (0.2.14: no inset). A diagonal slides
    // down inside the band while x stays at the edge.
    bool heldInside = fabs(held.x - (edge - 1)) < 0.5 && (diagonal
        ? held.y >= top + 24 - 0.5 && held.y < top + 48 : fabs(held.y - (top + 24)) < 0.5);
    bool firstInwardProgress = false;
    double exitSteps[20] = {0};
    for (int i = 0; i < 20; i++) {
        NXEventData release = {0};
        release.mouseMove.dx = downExit ? 0 : -12;
        release.mouseMove.dy = downExit ? 12 : 0;
        kern_return_t r = IOHIDPostEvent(connection, NX_MOUSEMOVED,
            (IOGPoint){downExit ? 0 : -12, downExit ? 12 : 0}, &release, kNXEventDataVersion, 0, kIOHIDSetRelativeCursorPosition);
        if (r) { err = r; break; }
        usleep(25000);
        exitSteps[i] = downExit ? position().y - held.y : held.x - position().x;
        if (i == 0) firstInwardProgress = downExit ? position().y > held.y + 1 : position().x < held.x - 1;
    }
    fprintf(stderr, "Exit progress:"); for (int i=0;i<20;i++) fprintf(stderr, " %.1f", exitSteps[i]); fprintf(stderr, "\n");
    CGPoint released = position();
    bool relativeRelease = downExit ? released.y > held.y + 100 : released.x < held.x - 100;
    absolute(source, CGPointMake(edge - 120, top + 120));
    absolute(source, CGPointMake(edge - 12, CGRectGetMidY(main)));
    NXEventData data = {0}; data.mouseMove.dx = 40;
    kern_return_t releaseErr = IOHIDPostEvent(connection, NX_MOUSEMOVED, (IOGPoint){40,0}, &data, kNXEventDataVersion, 0, kIOHIDSetRelativeCursorPosition);
    usleep(100000); bool normalCross = position().x >= edge;
    absolute(source, CGPointMake(edge - 120, CGRectGetMidY(main))); absolute(source, original);
    printf("{\"testInput\":\"IOHID relative movement\",\"escapedSamples\":%d,\"movedSamples\":%d,\"samples\":%d,\"maxOutsidePoints\":%.2f,\"heldX\":%.2f,\"heldY\":%.2f,\"postError\":%u,\"releaseError\":%u,\"normalCrossingAllowed\":%s,\"releaseDirection\":\"%s\",\"firstInwardProgress\":%s,\"relativeRelease\":%s,\"unexpectedMotionEvents\":%d,\"passed\":%s}\n",escapes,movedSamples,count,maxOutside,held.x,held.y,err,releaseErr,normalCross?"true":"false",diagonal?"left-after-diagonal":downExit?"down":"left",firstInwardProgress?"true":"false",relativeRelease?"true":"false",atomic_load(&unexpected),!err&&!releaseErr&&!escapes&&heldInside&&normalCross&&firstInwardProgress&&relativeRelease?"true":"false");
    CFRelease(source); IOServiceClose(connection);
    return !err&&!releaseErr&&!escapes&&heldInside&&normalCross&&firstInwardProgress&&relativeRelease ? 0 : 1;
}
