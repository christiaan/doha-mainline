// SPDX-License-Identifier: Apache-2.0
/*
 * ssc_core: the Android-free part of doha's sensors HAL (Forgejo #225,
 * S4): SSC request messages, decoding of indications and attributes,
 * the mapping of Android rates to SSC requests, QTimer ticks to
 * CLOCK_BOOTTIME and the axis remap. No libbinder or libfmq here, so
 * the host test (sensors/test/ssc_core_test.cpp) builds it with a plain
 * g++. Framing comes from mainline/sensors/ssc-common.h (copied next to
 * this file by build.sh sync). Protocol: docs/mainline/SENSORS.md and
 * the #225 S1 spec (Qualcomm's BSD sensinghub .proto files).
 */
#pragma once

#include <stddef.h>
#include <stdint.h>

#include <string>
#include <utility>
#include <vector>

namespace ssc {

// SSC message ids (sns_std_sensor.proto, sns_client.proto, sns_cal.proto, ...)
enum : uint32_t {
    kMsgAttrReq = 1,
    kMsgFlushReq = 2,
    kMsgDisable = 10,
    kMsgAttrEvent = 128,
    kMsgFlushEvent = 129,
    kMsgErrorEvent = 130,
    kMsgSuidReq = 512,
    kMsgEnableRate = 513,     // sns_std_sensor_config {1 sample_rate}
    kMsgEnableOnChange = 514, // no body
    kMsgSuidEvent = 768,      // answer of the lookup SUID
    kMsgPhysConfig = 768,     // from a physical sensor (same id, other SUID)
    kMsgProxEvent = 769,
    kMsgCalEvent = 1022,
    kMsgSensorEvent = 1025,
    kMsgProxRecurrent = 1031,
};

enum StreamType { kStreamUnknown = -1, kStreaming = 0, kOnChange = 1, kSingleOutput = 2 };

struct Suid {
    uint64_t lo = 0, hi = 0;
    bool operator==(const Suid& o) const { return lo == o.lo && hi == o.hi; }
    bool valid() const { return lo || hi; }
};

constexpr Suid kLookupSuid{0xababababababababULL, 0xababababababababULL};

// What a sensor's attribute event (128) says; unset fields keep defaults.
struct Attrs {
    std::string name, vendor, type;
    int64_t version = -1;
    int streamType = kStreamUnknown;
    std::vector<float> rates;                       // attr 6, Hz
    std::vector<float> resolutions;                 // attr 7
    std::vector<std::pair<float, float>> ranges;    // attr 11
    std::vector<int64_t> activeCurrentUa;           // attr 9
    int64_t fifoSize = 0;                           // attr 8
    int64_t hwId = 0;                               // attr 18
    bool physical = false;                          // attr 21
    bool available = true;                          // attr 3
    float selResolution = 0;                        // attr 23
    bool hasSelRange = false;                       // attr 24
    std::pair<float, float> selRange{0, 0};
};

// One event of an indication (sns_client_event_msg.event).
struct RawEvent {
    uint32_t msgId = 0;
    uint64_t ticks = 0;
    const uint8_t* payload = nullptr;  // points into the indication buffer
    size_t len = 0;
};

// Decoded 1025 / 769 / 1031 / 1022 / 768 payloads.
struct Sample {
    float data[8] = {};
    int n = 0;
    int status = 0;     // sns_std_sensor_sample_status: 0 unreliable .. 3 high
};
struct ProxSample {
    int near = 0;       // 1 near, 0 far
    uint32_t raw = 0;
    int status = 0;
};
struct CalSample {
    float bias[3] = {};
    int nBias = 0;
    int status = 0;
};

// ---- messages to the SSC (complete QMI 0x20 requests; thread-safe) ----
// wakeup: susp_config.delivery_type WAKEUP (0) or NO_WAKEUP (1).
std::vector<uint8_t> buildSuidLookup(const std::string& dataType, bool defaultOnly);
std::vector<uint8_t> buildAttrReq(Suid s);
std::vector<uint8_t> buildEnableRate(Suid s, float hz, uint32_t batchUs, bool wakeup);
std::vector<uint8_t> buildEnableOnChange(Suid s, uint32_t batchUs, bool wakeup);
std::vector<uint8_t> buildFlush(Suid s, bool wakeup);
std::vector<uint8_t> buildDisable(Suid s);

// ---- receiving ----
struct QmiMessage {
    unsigned type = 0, msgId = 0;  // QMI type (2 response, 4 indication), 0x20/0x21/0x22
    int result = -1;               // response: QMI result (0 = success)
    int snsResult = -1;            // response: TLV 0x11 SSC result
    std::vector<std::vector<uint8_t>> payloads;  // indications: sns_client_event_msg bytes
};
// One QMI message from fd without blocking; false if none is waiting.
// Uses ssc-common.h's static buffer: call from one thread only.
bool receiveQmi(int fd, QmiMessage* m);

// ---- decoding ----
// sns_client_event_msg: source SUID and its events, in order.
bool parseIndication(const uint8_t* pb, size_t len, Suid* src, std::vector<RawEvent>* out);
// 768 sns_suid_event from the lookup SUID: data type and SUIDs.
void parseSuidEvent(const uint8_t* pb, size_t len, std::string* dataType, std::vector<Suid>* out);
// 128 sns_std_attr_event, merged into *a.
void parseAttrs(const uint8_t* pb, size_t len, Attrs* a);
bool decodeSensorEvent(const uint8_t* pb, size_t len, Sample* s);
bool decodeProxEvent(const uint8_t* pb, size_t len, ProxSample* p);
bool decodeCalEvent(const uint8_t* pb, size_t len, CalSample* c);
// 768 physical config: sample rate in Hz, or <0 if absent.
float decodePhysConfigRate(const uint8_t* pb, size_t len);

// ---- Android rate/latency -> SSC request ----
struct RateRequest {
    float hz = 0;          // for msg 513; 0 for on-change
    uint32_t batchUs = 0;  // sns_std_request.batching.batch_period
};
// samplingPeriodNs and maxReportLatencyNs as ISensors::batch() gets them;
// rates = attr 6 (may be empty); fifo = what the HAL advertises.
RateRequest mapRate(int64_t samplingPeriodNs, int64_t maxReportLatencyNs,
                    const std::vector<float>& rates, int32_t minDelayUs, int32_t maxDelayUs,
                    bool fifo);

// ---- timestamps ----
// SSC event timestamps are ticks of the Qualcomm global counter
// (QTimer, 19.2 MHz on SM6125; checked in S2), the counter the AP reads
// as CNTVCT_EL0. Conversion: offset = CLOCK_BOOTTIME - counter, sampled
// together on the AP at each indication (see SENSORS.md, "HAL").
int64_t ticksToNs(uint64_t ticks, uint64_t hz);

class TimeSync {
  public:
    explicit TimeSync(uint64_t hz = 19200000) : mHz(hz ? hz : 19200000) {}
    // A pair read on the AP: counter and CLOCK_BOOTTIME ns at (about) the same time.
    void update(uint64_t nowTicks, int64_t nowBootNs);
    // Boottime ns of an event; never later than the last update's boottime;
    // ticks 0 or no update yet: the arrival time.
    int64_t toBoottime(uint64_t ticks) const;
    int64_t offsetNs() const { return mOffset; }
    bool valid() const { return mValid; }
    uint64_t hz() const { return mHz; }

  private:
    uint64_t mHz;
    int64_t mOffset = 0, mLastBoot = 0;
    bool mValid = false;
};

// ---- axes ----
// "+x,+y,+z" (identity) or e.g. "-y,+x,+z": output axis i = sign * input axis.
struct AxisMap {
    int src[3] = {0, 1, 2};
    float sign[3] = {1, 1, 1};
    bool parse(const std::string& spec);
    void apply(const float in[3], float out[3]) const;
};

}  // namespace ssc
