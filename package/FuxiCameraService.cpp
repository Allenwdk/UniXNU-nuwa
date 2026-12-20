// SPDX-License-Identifier: BSD-2-Clause-Patent
// Publishes the native IOKit "AppleCamera" service matched by iOS 27 CMCapture.framework
// (ProbeCameraDriverService table entry 0: "AppleCamera" -> "/System/Library/MediaCapture/ISP.mediacapture"
// -> "ISPCaptureDeviceCreate"). Phase 1 registers the service with zero camera hardware touches so
// cameracaptured loads our native ISP.mediacapture HAL plugin cleanly; Phase 2 will attach a
// FuxiCameraUserClient backed by SM8550 CCI/CSIPHY/IFE front-camera capture.
#include <IOKit/IOService.h>
#include <IOKit/IOPlatformExpert.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <IOKit/IOLib.h>
#include <libkern/c++/OSBoolean.h>
#include <libkern/c++/OSDictionary.h>
#include <libkern/c++/OSNumber.h>

extern "C" {
// [0] state (1 published; negative on failure), [1] postModLoad status, [2] last torch level, [3] last torch rc
volatile int32_t native_camera_service[4];
int fuxi_flash_set_torch(uint32_t level_milli);
bool fuxi_flash_available(void);
}

class AppleCamera : public IOService {
    OSDeclareDefaultStructors(AppleCamera)
public:
    bool startCamera() {
        setProperty("NativeSandboxGrantProcess", "cameracaptured,mediaserverd,SpringBoard");
        setProperty("FuxiCameraPhase", "1-mock");
        setProperty("fuxi-torch-available", kOSBooleanTrue);
        setProperty("fuxi-torch-level", 0ULL, 32);
        /* Publish IODeviceTree:/arm-io/isp (camera-front=1, camera-rear=1, camera-flash=1) matching real V57AP
         * DeviceTree so MobileGestalt reports Front/Rear/Still/Flashlight capabilities and SpringBoard
         * exposes Camera.app and Control Center Flashlight. */
        if (IORegistryEntry *armIo = IORegistryEntry::fromPath("/arm-io", gIODTPlane)) {
            const uint32_t one = 1;
            setProperty("camera-front", (void *)&one, sizeof(one));
            setProperty("camera-rear", (void *)&one, sizeof(one));
            setProperty("camera-flash", (void *)&one, sizeof(one));
            setProperty("device_type", (void *)"isp", 4);
            setName("isp", gIODTPlane);
            attachToParent(armIo, gIODTPlane);
            armIo->release();
        }
        registerService();
        return true;
    }

    IOReturn setProperties(OSObject *properties) override {
        OSDictionary *dict = OSDynamicCast(OSDictionary, properties);
        if (!dict) return kIOReturnBadArgument;
        if (OSNumber *lvl = OSDynamicCast(OSNumber, dict->getObject("fuxi-torch-level"))) {
            uint32_t level = lvl->unsigned32BitValue();
            if (level > 1000u) level = 1000u;
            const int rc = fuxi_flash_set_torch(level);
            native_camera_service[2] = static_cast<int32_t>(level);
            native_camera_service[3] = static_cast<int32_t>(rc);
            setProperty("fuxi-torch-level", static_cast<unsigned long long>(level), 32);
            setProperty("fuxi-torch-available", fuxi_flash_available() ? kOSBooleanTrue : kOSBooleanFalse);
            return (rc == 0) ? kIOReturnSuccess : kIOReturnIOError;
        }
        return kIOReturnSuccess;
    }
};
OSDefineMetaClassAndStructors(AppleCamera, IOService)

extern "C" void fuxi_camera_service_start(void) {
    AppleCamera *cam = OSTypeAlloc(AppleCamera);
    if (!cam || !cam->init() || !cam->attach(IOService::getPlatform())) {
        if (cam) cam->release();
        native_camera_service[0] = -1;
        IOLog("[fuxi-camera] AppleCamera attach failed\n");
        return;
    }
    if (!cam->start(IOService::getPlatform()) || !cam->startCamera()) {
        native_camera_service[0] = -2;
        cam->detach(IOService::getPlatform());
        cam->release();
        IOLog("[fuxi-camera] AppleCamera start failed\n");
        return;
    }
    native_camera_service[0] = 1;
    IOLog("[fuxi-camera] AppleCamera service published\n");
}
