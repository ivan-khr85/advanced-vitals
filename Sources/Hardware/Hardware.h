// Two public interfaces of macOS that Swift can't use directly, because their headers belong to no module and rely on
// macros.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/nvme/NVMeSMARTLibExternal.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

typedef struct {
    uint64_t received;
    uint64_t sent;
} InterfaceTraffic;

/// The bytes that went through a network interface since the Mac started. The other ways to ask, getifaddrs and
/// NET_RT_IFLIST2, give apps that aren't Apple's only the lower 32 bits.
static inline bool ReadInterfaceTraffic(unsigned index, InterfaceTraffic *traffic) {
    int query[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, (int)index, IFDATA_GENERAL};
    struct ifmibdata data;
    size_t size = sizeof data;
    if (sysctl(query, sizeof query / sizeof *query, &data, &size, NULL, 0) != 0) return false;
    *traffic = (InterfaceTraffic){.received = data.ifmd_data.ifi_ibytes, .sent = data.ifmd_data.ifi_obytes};
    return true;
}

/// The drives that have this property in the I/O Registry can be asked.
#define NVMeSMARTCapable "NVMe SMART Capable"

typedef struct {
    /// Not zero when the drive itself reports a problem.
    uint8_t warning;
    /// The part of the rated endurance that is used up, in percent. It can go past 100.
    uint8_t used;
    uint8_t spare;
    uint8_t spareThreshold;
    uint64_t bytesRead;
    uint64_t bytesWritten;
    uint64_t powerCycles;
    uint64_t powerOnHours;
    uint64_t unsafeShutdowns;
    uint64_t mediaErrors;
} NVMeHealth;

static inline bool NVMeReadHealth(io_service_t drive, NVMeHealth *health) {
    IOCFPlugInInterface **plugIn = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(drive, kIONVMeSMARTUserClientTypeID, kIOCFPlugInInterfaceID, &plugIn, &score) != kIOReturnSuccess || !plugIn) return false;
    IONVMeSMARTInterface **smart = NULL;
    (*plugIn)->QueryInterface(plugIn, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), (LPVOID *)&smart);
    NVMeSMARTData data = {0};
    bool answered = smart && (*smart)->SMARTReadData(smart, &data) == kIOReturnSuccess;
    if (answered) {
        // The log counts data in thousands of 512-byte sectors.
        const uint64_t unit = 512000;
        *health = (NVMeHealth){
            .warning = data.CRITICAL_WARNING,
            .used = data.PERCENTAGE_USED,
            .spare = data.AVAILABLE_SPARE,
            .spareThreshold = data.AVAILABLE_SPARE_THRESHOLD,
            .bytesRead = data.DATA_UNITS_READ[0] * unit,
            .bytesWritten = data.DATA_UNITS_WRITTEN[0] * unit,
            .powerCycles = data.POWER_CYCLES[0],
            .powerOnHours = data.POWER_ON_HOURS[0],
            .unsafeShutdowns = data.UNSAFE_SHUTDOWNS[0],
            .mediaErrors = data.MEDIA_ERRORS[0],
        };
    }
    if (smart) (*smart)->Release(smart);
    IODestroyPlugInInterface(plugIn);
    return answered;
}
