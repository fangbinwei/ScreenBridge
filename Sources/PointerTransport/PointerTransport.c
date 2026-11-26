#include "PointerTransport.h"
#include <IOKit/IOKitLib.h>
#include <IOKit/hidsystem/IOHIDLib.h>
#include <IOKit/hidsystem/IOHIDShared.h>
#include <math.h>
#include <limits.h>

uint32_t SBPointerOpen(void) {
    // Use existing Accessibility/post-event access; never request more access here.
    if (IOHIDCheckAccess(kIOHIDRequestTypePostEvent) != kIOHIDAccessTypeGranted) return 0;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"));
    if (!service) return 0;
    io_connect_t connection = 0;
    kern_return_t error = IOServiceOpen(service, mach_task_self(), kIOHIDParamConnectType, &connection);
    IOObjectRelease(service);
    return error == KERN_SUCCESS ? connection : 0;
}
int32_t SBPointerPlace(uint32_t connection, double x, double y) {
    if (!connection || !isfinite(x) || !isfinite(y) || x < SHRT_MIN || x > SHRT_MAX || y < SHRT_MIN || y > SHRT_MAX) return kIOReturnBadArgument;
    NXEventData event = {0};
    IOGPoint point = {(short)llround(x), (short)llround(y)};
    // The legacy HID positioning API resets the relative-input origin too.
    // CGWarp changes the visible point but left a stale origin in integration tests.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return IOHIDPostEvent(connection, NX_MOUSEMOVED, point, &event, kNXEventDataVersion, 0, kIOHIDSetCursorPosition);
#pragma clang diagnostic pop
}
void SBPointerClose(uint32_t connection) { if (connection) IOServiceClose(connection); }
