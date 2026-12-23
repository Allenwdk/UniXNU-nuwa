// SPDX-License-Identifier: BSD-2-Clause-Patent
// Pure-kernel UVC 1.1 Bulk-IN protocol descriptors and packet helpers for Xiaomi 13 (fuxi).
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace fuxi_uvc {

constexpr uint32_t kCamRear  = 0u; // Sony IMX800 Leica Main (CCI0)
constexpr uint32_t kCamFront = 1u; // OmniVision OV32C Front (CCI1)
constexpr uint32_t kCamCount = 2u;

constexpr uint16_t kUsbVendorId      = 0x2717u; // Xiaomi
constexpr uint16_t kUsbProductFront  = 0x8550u;
constexpr uint16_t kUsbProductRear   = 0x8551u;

constexpr uint32_t kFrameWidth       = 1280u;
constexpr uint32_t kFrameHeight      = 720u;
constexpr uint32_t kFrameBytes       = kFrameWidth * kFrameHeight * 2u; // 1,843,200 B YUY2
constexpr uint32_t kMaxPayloadBytes  = 65536u;
constexpr uint32_t kFrameInterval100 = 333333u;   // 30 fps in 100 ns units
constexpr uint32_t kClockHz          = 48000000u; // 48 MHz UVC clock
constexpr uint32_t kHeaderBytes      = 12u;

struct __attribute__((packed)) UsbSetupPacket {
    uint8_t  bmRequestType;
    uint8_t  bRequest;
    uint16_t wValue;
    uint16_t wIndex;
    uint16_t wLength;
};
static_assert(sizeof(UsbSetupPacket) == 8, "USB setup packet size");

struct __attribute__((packed)) UvcProbeCommit {
    uint16_t bmHint;
    uint8_t  bFormatIndex;
    uint8_t  bFrameIndex;
    uint32_t dwFrameInterval;
    uint16_t wKeyFrameRate;
    uint16_t wPFrameRate;
    uint16_t wCompQuality;
    uint16_t wCompWindowSize;
    uint16_t wDelay;
    uint32_t dwMaxVideoFrameSize;
    uint32_t dwMaxPayloadTransferSize;
    uint32_t dwClockFrequency;
    uint8_t  bmFramingInfo;
    uint8_t  bPreferedVersion;
    uint8_t  bMinVersion;
    uint8_t  bMaxVersion;
};
static_assert(sizeof(UvcProbeCommit) == 34, "UVC 1.1 Probe/Commit struct size");

inline constexpr uint8_t kDeviceDescTemplate[18] = {
    18,         // bLength
    0x01,       // bDescriptorType = DEVICE
    0x00, 0x02, // bcdUSB = 2.00
    0xEF,       // bDeviceClass = Misc (IAD)
    0x02,       // bDeviceSubClass = Common
    0x01,       // bDeviceProtocol = IAD
    64,         // bMaxPacketSize0
    0x17, 0x27, // idVendor = 0x2717 (Xiaomi)
    0x51, 0x85, // idProduct = 0x8551 (Rear) / 0x8550 (Front)
    0x00, 0x01, // bcdDevice = 1.00
    1,          // iManufacturer
    2,          // iProduct
    3,          // iSerialNumber
    1,          // bNumConfigurations
};

inline constexpr uint8_t kDeviceQualDesc[10] = {
    10, 0x06, 0x00, 0x02, 0xEF, 0x02, 0x01, 64, 1, 0
};

inline constexpr uint8_t kConfigDesc[182] = {
    9, 0x02, 182, 0,
    2, 1, 0, 0x80, 250,

    8, 0x0B, 0, 2, 0x0E, 0x03, 0x00, 2,

    // Interface 0: VideoControl (VC)
    9, 0x04, 0, 0, 1, 0x0E, 0x01, 0x00, 2,
    13, 0x24, 0x01, 0x10, 0x01, 51, 0x00, 0x00, 0x6C, 0xDC, 0x02, 1, 1,
    18, 0x24, 0x02, 1, 0x01, 0x02, 0, 0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 3, 0x00, 0x00, 0x00,
    11, 0x24, 0x05, 2, 1, 0x00, 0x00, 2, 0x00, 0x00, 0,
    9, 0x24, 0x03, 3, 0x01, 0x01, 0, 2, 0,
    7, 0x05, 0x82, 0x03, 16, 0x00, 8,
    5, 0x25, 0x03, 16, 0x00,

    // Interface 1: VideoStreaming (VS) Bulk-IN
    9, 0x04, 1, 0, 1, 0x0E, 0x02, 0x00, 0,
    14, 0x24, 0x01, 1, 77, 0x00, 0x81, 0x00, 3, 0x00, 0x00, 0x00, 1, 0x00,
    27, 0x24, 0x04, 1, 1,
    0x59, 0x55, 0x59, 0x32, 0x00, 0x00, 0x10, 0x00,
    0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71,
    16, 1, 16, 9, 0x00, 0x00,
    30, 0x24, 0x05, 1, 0x00,
    0x00, 0x05, 0xD0, 0x02,
    0x00, 0x00, 0x5E, 0x1A, 0x00, 0x00, 0x5E, 0x1A,
    0x00, 0x20, 0x1C, 0x00, 0x15, 0x16, 0x05, 0x00,
    1, 0x15, 0x16, 0x05, 0x00,
    6, 0x24, 0x0D, 1, 1, 4,
    7, 0x05, 0x81, 0x02, 0x00, 0x02, 0x00,
};

inline uint32_t buildDeviceDesc(uint32_t camIdx, uint8_t out[18])
{
    memcpy(out, kDeviceDescTemplate, sizeof(kDeviceDescTemplate));
    const uint16_t pid = (camIdx == kCamFront) ? kUsbProductFront : kUsbProductRear;
    out[10] = static_cast<uint8_t>(pid & 0xffu);
    out[11] = static_cast<uint8_t>(pid >> 8);
    return sizeof(kDeviceDescTemplate);
}

inline uint32_t buildStringDesc(uint8_t idx, uint32_t camIdx, uint8_t *out, uint32_t cap)
{
    if (idx == 0) {
        if (cap < 4) return 0;
        out[0] = 4; out[1] = 0x03; out[2] = 0x09; out[3] = 0x04;
        return 4;
    }
    const char *s = nullptr;
    if (idx == 1)      s = "Xiaomi";
    else if (idx == 2) s = (camIdx == kCamRear) ? "Xiaomi 13 Rear Camera"
                                                : "Xiaomi 13 Front Camera";
    else if (idx == 3) s = (camIdx == kCamRear) ? "FUXI-IMX800-REAR"
                                                : "FUXI-OV32C-FRONT";
    else return 0;

    const size_t len = strlen(s);
    uint32_t total = static_cast<uint32_t>(2 + len * 2);
    if (total > 254u) total = 254u;
    if (total > cap) total = cap;
    if (total < 2u) return 0;
    out[0] = static_cast<uint8_t>(2 + len * 2);
    out[1] = 0x03;
    for (size_t i = 0; i < len && (2 + i * 2 + 1) < total; ++i) {
        out[2 + i * 2]     = static_cast<uint8_t>(s[i]);
        out[2 + i * 2 + 1] = 0;
    }
    return total;
}

inline UvcProbeCommit defaultProbeCommit()
{
    UvcProbeCommit p{};
    p.bmHint = 1u;
    p.bFormatIndex = 1u;
    p.bFrameIndex = 1u;
    p.dwFrameInterval = kFrameInterval100;
    p.wDelay = 33u;
    p.dwMaxVideoFrameSize = kFrameBytes;
    p.dwMaxPayloadTransferSize = kMaxPayloadBytes;
    p.dwClockFrequency = kClockHz;
    p.bmFramingInfo = 0x03u;
    p.bPreferedVersion = 1u;
    p.bMinVersion = 1u;
    p.bMaxVersion = 1u;
    return p;
}

inline uint32_t computeChunkSize(uint32_t frameOff, uint32_t reqLen, bool *isEof)
{
    const uint32_t maxChunk = (reqLen > kHeaderBytes) ? (reqLen - kHeaderBytes) : 0u;
    const uint32_t rem = (frameOff < kFrameBytes) ? (kFrameBytes - frameOff) : 0u;
    const uint32_t payload = (rem < maxChunk) ? rem : maxChunk;
    if (isEof) *isEof = (frameOff + payload >= kFrameBytes);
    return payload;
}

inline void buildPayloadHeader(uint8_t hdr[12], uint8_t fid, bool isEof, uint32_t framePts, uint16_t sof)
{
    hdr[0] = static_cast<uint8_t>(kHeaderBytes);
    hdr[1] = static_cast<uint8_t>((fid & 1u) | 0x80u | 0x04u | 0x08u | (isEof ? 0x02u : 0x00u));
    memcpy(hdr + 2, &framePts, 4);
    memcpy(hdr + 6, &framePts, 4);
    memcpy(hdr + 10, &sof, 2);
}

} // namespace fuxi_uvc
