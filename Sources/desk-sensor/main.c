#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hid/IOHIDDevice.h>
#include <mach/mach_time.h>
#include <math.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    int usage;
    IOHIDDeviceRef device;
    unsigned char buffer[4096];
    unsigned long reports;
    unsigned long rejected;
    double last, xyz[3];
} Endpoint;

static Endpoint accel = {.usage=3}, gyro = {.usage=9};
// Lid angle sensor (HID sensor page 0x20, usage 0x8A). Absent on some Macs.
static IOHIDDeviceRef lidDevice;
static double lidDegrees = NAN, lidStamp;
static double secondsPerTick, epoch, firstAccel;
static bool binary;
static volatile sig_atomic_t stopped;
static void finish(int sig) { stopped = 1; }

static int number(io_service_t service, CFStringRef key) {
    CFTypeRef v = IORegistryEntryCreateCFProperty(service, key, NULL, 0);
    int out = -1;
    if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberIntType, &out);
    if (v) CFRelease(v);
    return out;
}

static void receive(void *context, IOReturn status, void *sender, IOHIDReportType type,
                    uint32_t id, uint8_t *bytes, CFIndex length, uint64_t stamp) {
    Endpoint *e = context;
    if (status != kIOReturnSuccess || type != kIOHIDReportTypeInput || length != 22 || !stamp) {
        e->rejected++;
        return;
    }
    double t = stamp * secondsPerTick;
    if (t <= e->last) { e->rejected++; return; }
    for (int i=0; i<3; i++) {
        int32_t value;
        memcpy(&value, bytes+6+4*i, sizeof value); // Target is little-endian arm64.
        e->xyz[i] = value / 65536.0;
    }
    e->last = t;
    e->reports++;
    if (e != &accel) return;
    if (accel.reports == 1) firstAccel = t;
    bool hasGyro = gyro.reports && fabs(gyro.last-t) < 0.05;
    // A lid reading older than half a second is treated as unavailable.
    double lid = isfinite(lidDegrees) && t-lidStamp < 0.5 ? lidDegrees : NAN;
    if (binary) {
        // DTS2: eight little-endian IEEE 754 doubles on the supported arm64 Macs.
        double row[] = {epoch+t, e->xyz[0], e->xyz[1], e->xyz[2],
                        hasGyro ? gyro.xyz[0] : NAN, hasGyro ? gyro.xyz[1] : NAN,
                        hasGyro ? gyro.xyz[2] : NAN, lid};
        if (fwrite(row, sizeof row, 1, stdout) != 1) stopped = 1;
        return;
    }
    printf("%.6f,%.8f,%.8f,%.8f,", epoch+t, e->xyz[0], e->xyz[1], e->xyz[2]);
    if (hasGyro)
        printf("%.6f,%.6f,%.6f", gyro.xyz[0], gyro.xyz[1], gyro.xyz[2]);
    else printf(",,");
    printf(",OTHER,hardware,");
    if (isfinite(lid)) printf("%.0f", lid);
    putchar('\n');
}

static void connectDevices(void) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDevice"), &it)) return;
    io_service_t svc;
    while ((svc=IOIteratorNext(it))) {
        int usage = number(svc, CFSTR("PrimaryUsage"));
        Endpoint *e = usage==3 ? &accel : usage==9 ? &gyro : NULL;
        if (e && !e->device && number(svc, CFSTR("PrimaryUsagePage"))==0xff00) {
            IOHIDDeviceRef device = IOHIDDeviceCreate(NULL, svc);
            IOReturn result = device ? IOHIDDeviceOpen(device, kIOHIDOptionsTypeNone) : kIOReturnNoDevice;
            fprintf(stderr, "%s open 0x%08x\n", usage==3?"accel":"gyro", result);
            if (result==kIOReturnSuccess) {
                e->device=device;
                IOHIDDeviceRegisterInputReportWithTimeStampCallback(device, e->buffer, sizeof e->buffer, receive, e);
                IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
            } else if (device) CFRelease(device);
        }
        if (!lidDevice && usage==0x8A && number(svc, CFSTR("PrimaryUsagePage"))==0x20) {
            IOHIDDeviceRef device = IOHIDDeviceCreate(NULL, svc);
            IOReturn result = device ? IOHIDDeviceOpen(device, kIOHIDOptionsTypeNone) : kIOReturnNoDevice;
            fprintf(stderr, "lid open 0x%08x\n", result);
            if (result==kIOReturnSuccess) lidDevice=device;
            else if (device) CFRelease(device);
        }
        IOObjectRelease(svc);
    }
    IOObjectRelease(it);
}

static void pollLid(CFRunLoopTimerRef timer, void *info) {
    if (!lidDevice) return;
    uint8_t report[8] = {0};
    CFIndex length = sizeof report;
    // Feature report 1 carries the hinge angle in whole degrees (little-endian).
    if (IOHIDDeviceGetReport(lidDevice, kIOHIDReportTypeFeature, 1, report, &length)==kIOReturnSuccess && length>=3) {
        int degrees = report[1] | report[2]<<8;
        if (degrees>=0 && degrees<=360) {
            lidDegrees = degrees;
            lidStamp = mach_absolute_time()*secondsPerTick;
        }
    }
}

// Explicit opt-in for dormant drivers. Only touch the two selected SPU motion services.
static void activate(void) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDriver"), &it)) return;
    io_service_t svc;
    while ((svc=IOIteratorNext(it))) {
        int usage = number(svc, CFSTR("PrimaryUsage"));
        if ((usage==3 || usage==9) && number(svc, CFSTR("PrimaryUsagePage"))==0xff00) {
            CFStringRef keys[]={CFSTR("SensorPropertyPowerState"), CFSTR("SensorPropertyReportingState"), CFSTR("ReportInterval")};
            int values[]={1,1,8000};
            for (int k=0;k<3;k++) {
                CFNumberRef n=CFNumberCreate(NULL,kCFNumberIntType,&values[k]);
                IOReturn r=IORegistryEntrySetCFProperty(svc,keys[k],n);
                fprintf(stderr,"usage %d activation property %d: 0x%08x\n",usage,k,r);
                CFRelease(n);
            }
        }
        IOObjectRelease(svc);
    }
    IOObjectRelease(it);
}

int main(int argc, char **argv) {
    double duration=0;
    bool wake=false;
    for (int i=1;i<argc;i++) {
        if (!strcmp(argv[i],"--activate")) wake=true;
        else if (!strcmp(argv[i],"--binary")) binary=true;
        else if (!strcmp(argv[i],"--seconds") && i+1<argc && (duration=atof(argv[++i]))>0 && isfinite(duration)) {}
        else { fputs("Usage: desk-sensor [--seconds N] [--activate] [--binary]\n",stderr); return 2; }
    }
    signal(SIGINT,finish); signal(SIGTERM,finish); signal(SIGPIPE,finish);
    setvbuf(stdout,NULL,_IOFBF,32768);
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    secondsPerTick=1e-9*tb.numer/tb.denom;
    double start=mach_absolute_time()*secondsPerTick;
    struct timespec now;
    clock_gettime(CLOCK_REALTIME,&now);
    epoch=now.tv_sec+now.tv_nsec*1e-9-start;
    connectDevices();
    if (!accel.device) { fputs("No readable accelerometer. Try the isolated reader from Terminal.\n",stderr); return 3; }
    if (wake) activate();
    if (lidDevice) {
        CFRunLoopTimerRef timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent(), 0.05, 0, 0, pollLid, NULL);
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, kCFRunLoopDefaultMode);
        CFRelease(timer);
    }
    if (binary) fwrite("DTS2", 1, 4, stdout);
    else puts("time_s,ax_g,ay_g,az_g,gx_dps,gy_dps,gz_dps,label,source,lid_deg");
    while (!stopped) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode,0.1,false);
        if (fflush(stdout)==EOF) break;
        double t=mach_absolute_time()*secondsPerTick;
        if ((duration && t-start>=duration) || t-(accel.reports ? accel.last : start)>4) break;
    }
    fprintf(stderr,"accel %lu, gyro %lu, rejected %lu, delivered %.2f Hz\n",
            accel.reports,gyro.reports,accel.rejected+gyro.rejected,
            accel.reports>1?(accel.reports-1)/(accel.last-firstAccel):0);
    Endpoint *endpoints[]={&accel,&gyro};
    for (int i=0;i<2;i++) if (endpoints[i]->device) {
        IOHIDDeviceUnscheduleFromRunLoop(endpoints[i]->device,CFRunLoopGetCurrent(),kCFRunLoopDefaultMode);
        IOHIDDeviceClose(endpoints[i]->device,0);
        CFRelease(endpoints[i]->device);
    }
    if (lidDevice) { IOHIDDeviceClose(lidDevice,0); CFRelease(lidDevice); }
    return accel.reports ? 0 : 4;
}
