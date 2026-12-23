/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/*
 * CameraProbe.cpp - Board entry point for Xiaomi 13 (fuxi) SM8550 cameras (drivers/FuxiCamera).
 *
 * Enabled by default (cam=1; pass cam=0 to disable). Runs asynchronously so boot is never blocked,
 * probes all physical Leica/front sensors in kernel space via FuxiCamera, and exposes them via
 * the pure-kernel Virtual UVC 1.1 host controller (FuxiVirtualUvc.cpp).
 */
#include <IOKit/IOLib.h>
#include <kern/thread.h>
#include <pexpert/pexpert.h>
#include "QcomCameraDarwin.h"

extern "C" void fuxi_uvc_start(void) __attribute__((weak_import));

namespace {
void cameraWorker(void *, wait_result_t)
{
    thread_set_thread_name(current_thread(), "fuxi-camera");
    /* Allow QcomDwc3 / IOUSBHostFamily initial load to settle before attaching Virtual UVC. */
    IOSleep(4500);
    if (qcom_camera_probe() == 0 && &fuxi_uvc_start) {
        fuxi_uvc_start();
    }
    thread_terminate(current_thread());
}
}  // namespace

extern "C" void fuxi_camera_probe(void)
{
    unsigned enabled = 1;
    PE_parse_boot_argn("cam", &enabled, sizeof(enabled));
    if (!enabled) return;
    thread_t thread = nullptr;
    if (kernel_thread_start(cameraWorker, nullptr, &thread) == KERN_SUCCESS) {
        thread_deallocate(thread);
    }
}
