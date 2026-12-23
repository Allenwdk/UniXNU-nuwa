/* SPDX-License-Identifier: GPL-2.0-only */
/* The board half of VideoToolbox's paravirtualized codecs on fuxi: once VideoProbe.cpp has the iris platform up, the transport
 * registers its classes and publishes AppleVideoToolboxParavirtualizationDriver (drivers/QcomIris/kernel/VtParavirt.cpp), whose
 * host (VtHost.cpp) decodes/encodes on the iris device (IrisMedia.cpp). vt-paravirt=0 leaves VideoToolbox its own codecs. */
#include <IOKit/IOService.h>
#include <IOKit/IOUserClient.h>
#include <libkern/c++/OSIterator.h>
#include <string.h>

extern "C" int vt_paravirt_attach(void);
/* 1 attached, -1 failed, 0 not reached */
extern "C" volatile int native_vtpv_stats[4];
volatile int native_vtpv_stats[4];

extern "C" boolean_t native_vt_connect_granted(void *obj)
{
    IOUserClient *client = OSDynamicCast(IOUserClient, static_cast<OSObject *>(obj));
    return client && strcmp(client->getMetaClass()->getClassName(),
                            "AppleVideoToolboxParavirtualizationUserClient") == 0;
}

static void grantVideoToolboxSandbox(void)
{
    IOService *resources = IOService::getResourceService();
    if (!resources) return;
    OSIterator *it = resources->getChildIterator(gIOServicePlane);
    if (!it) return;
    while (OSObject *obj = it->getNextObject()) {
        IOService *svc = OSDynamicCast(IOService, obj);
        if (svc && strcmp(svc->getMetaClass()->getClassName(),
                          "AppleVideoToolboxParavirtualizationDriver") == 0) {
            svc->setProperty("NativeSandboxGrantProcess", "*");
            break;
        }
    }
    it->release();
}

/* Called by VideoProbe.cpp once the iris platform is ready. */
extern "C" void qcom_iris_video_publish(void)
{
    const int rc = vt_paravirt_attach();
    if (!rc) grantVideoToolboxSandbox();
    native_vtpv_stats[0] = rc ? -1 : 1;
}
