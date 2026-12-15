// SPDX-License-Identifier: Apache-2.0
/*
 * Host test of ssc_core (Forgejo #225, S4): no Android, no phone.
 *   g++ -std=c++17 -Wall -I<this dir> -I<mainline/sensors> \
 *       ssc_core.cpp ssc_core_test.cpp -o ssc_core_test && ./ssc_core_test
 * Not built by Soong (build.sh copies it along; Android.bp ignores it).
 */
#include "ssc_core.h"

#include <math.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#include <string>
#include <vector>

using namespace ssc;

static int fails, checks;
#define CHECK(c)                                                         \
    do {                                                                 \
        checks++;                                                        \
        if (!(c)) {                                                      \
            fails++;                                                     \
            fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #c); \
        }                                                                \
    } while (0)
#define NEAR(a, b, e) CHECK(fabs((double)(a) - (double)(b)) <= (e))

static std::string hex(const std::vector<uint8_t>& v) {
    std::string s;
    char b[3];
    for (uint8_t c : v) {
        snprintf(b, sizeof(b), "%02x", c);
        s += b;
    }
    return s;
}

// minimal protobuf writer for test inputs
struct W {
    std::vector<uint8_t> b;
    void varint(uint64_t v) {
        do {
            b.push_back((v & 0x7f) | (v > 0x7f ? 0x80 : 0));
            v >>= 7;
        } while (v);
    }
    W& tag(unsigned f, unsigned wt) { varint(f << 3 | wt); return *this; }
    W& u(unsigned f, uint64_t v) { tag(f, 0); varint(v); return *this; }
    W& fx32(unsigned f, uint32_t v) { tag(f, 5); for (int i = 0; i < 4; i++) b.push_back(v >> 8 * i); return *this; }
    W& fx64(unsigned f, uint64_t v) { tag(f, 1); for (int i = 0; i < 8; i++) b.push_back(v >> 8 * i); return *this; }
    W& flt(unsigned f, float x) { uint32_t u; memcpy(&u, &x, 4); return fx32(f, u); }
    W& bytes(unsigned f, const std::vector<uint8_t>& d) { tag(f, 2); varint(d.size()); b.insert(b.end(), d.begin(), d.end()); return *this; }
    W& str(unsigned f, const char* s) { return bytes(f, std::vector<uint8_t>(s, s + strlen(s))); }
};

static std::vector<uint8_t> suidMsg(Suid s) { W w; w.fx64(1, s.lo).fx64(2, s.hi); return w.b; }
static std::vector<uint8_t> event(uint32_t id, uint64_t ticks, const std::vector<uint8_t>& pl) {
    W w; w.fx32(1, id).fx64(2, ticks).bytes(3, pl); return w.b;
}

static void testRequests() {
    // S1 spec section 4: accel at 50 Hz, no batching, wakeup, txn 1 (first message built)
    Suid s{0x0123456789abcdefULL, 0xfedcba9876543210ULL};
    auto m = buildEnableRate(s, 50.f, 0, true);
    CHECK(hex(m) == "00010020003100012a0028000a1209efcdab8967452301111032547698badcfe15010200001a0408011000220712050d0000484210010001");
    // no-wakeup flips susp_config.delivery_type to 1; txn 2
    auto n = buildEnableRate(s, 50.f, 0, false);
    CHECK(n.size() == m.size() && n[1] == 2 && n[7 + 5 + 20 + 5 + 5] == 0x01);
    // batching 1 s: sns_std_request = 0a 04 08 c0 84 3d 12 05 ...
    auto b = buildEnableRate(s, 50.f, 1000000, false);
    std::string hb = hex(b);
    CHECK(hb.find("220d0a0408c0843d12050d00004842") != std::string::npos);
    // disable: msg 10, empty request (S1: 0a1209<suid>15 0a000000 1a0408011000 2200)
    auto d = buildDisable(s);
    CHECK(hex(d).find("150a0000001a04080110002200") != std::string::npos);
    // on-change enable: msg 514, empty request, no-wakeup
    auto oc = buildEnableOnChange(s, 0, false);
    CHECK(hex(oc).find("15020200001a04080110012200") != std::string::npos);
    auto lk = buildSuidLookup("accel", true);
    CHECK(hex(lk).find("0a0561636365") != std::string::npos);  // data_type "acce..."
    CHECK(hex(lk).find("10001801") != std::string::npos);  // register_updates 0, default_only 1
}

static void testIndication() {
    Suid s{0x1111, 0x2222};
    W ev;  // accel, unpacked floats then status
    ev.flt(1, 0.0096f).flt(1, -0.0575f).flt(1, 9.8685f).u(2, 3);
    W packed;  // gyro-like, packed floats
    {
        std::vector<uint8_t> fl;
        float v[3] = {0.5f, -1.f, 2.f};
        for (float x : v) { uint8_t t[4]; memcpy(t, &x, 4); fl.insert(fl.end(), t, t + 4); }
        packed.bytes(1, fl).u(2, 2);
    }
    W ind;
    ind.bytes(1, suidMsg(s)).bytes(2, event(1025, 1278090769ULL, ev.b)).bytes(2, event(1025, 1278090769ULL + 384000, packed.b));
    Suid src;
    std::vector<RawEvent> evs;
    CHECK(parseIndication(ind.b.data(), ind.b.size(), &src, &evs));
    CHECK(src == s);
    CHECK(evs.size() == 2);
    Sample a;
    CHECK(decodeSensorEvent(evs[0].payload, evs[0].len, &a));
    CHECK(a.n == 3 && a.status == 3);
    NEAR(a.data[2], 9.8685, 1e-4);
    CHECK(evs[0].ticks == 1278090769ULL);
    CHECK(decodeSensorEvent(evs[1].payload, evs[1].len, &a));
    CHECK(a.n == 3 && a.status == 2);
    NEAR(a.data[1], -1.0, 1e-6);

    W px; px.u(1, 1).u(2, 1010).u(3, 3);
    ProxSample p;
    CHECK(decodeProxEvent(px.b.data(), px.b.size(), &p) && p.near == 1 && p.raw == 1010 && p.status == 3);

    W cal; cal.flt(1, 1.5f).flt(1, -2.f).flt(1, 0.25f).flt(3, 1.f).u(4, 1);
    CalSample c;
    CHECK(decodeCalEvent(cal.b.data(), cal.b.size(), &c) && c.status == 1);
    NEAR(c.bias[1], -2.0, 1e-6);

    W pc; pc.flt(1, 52.f).u(2, 1);
    NEAR(decodePhysConfigRate(pc.b.data(), pc.b.size()), 52.0, 1e-6);

    W se; se.str(1, "accel").bytes(2, suidMsg(s)).bytes(2, suidMsg(Suid{5, 6}));
    std::string dt;
    std::vector<Suid> suids;
    parseSuidEvent(se.b.data(), se.b.size(), &dt, &suids);
    CHECK(dt == "accel" && suids.size() == 2 && suids[1].lo == 5);
}

static std::vector<uint8_t> attr(int id, const std::vector<std::vector<uint8_t>>& datas) {
    W val;
    for (auto& d : datas) val.bytes(1, d);
    W a;
    a.u(1, id).bytes(2, val.b);
    return a.b;
}
static std::vector<uint8_t> dStr(const char* s) { W w; w.str(2, s); return w.b; }
static std::vector<uint8_t> dFlt(float f) { W w; w.flt(3, f); return w.b; }
static std::vector<uint8_t> dInt(int64_t i) { W w; w.fx64(4, (uint64_t)i); return w.b; }
static std::vector<uint8_t> dBool(bool b) { W w; w.u(5, b); return w.b; }
static std::vector<uint8_t> dPair(float a, float b) {
    W sub; sub.bytes(1, dFlt(a)).bytes(1, dFlt(b));
    W w; w.bytes(1, sub.b); return w.b;
}

static void testAttrs() {
    W ev;
    ev.bytes(1, attr(0, {dStr("lsm6dso")}))
      .bytes(1, attr(1, {dStr("STMicro")}))
      .bytes(1, attr(2, {dStr("accel")}))
      .bytes(1, attr(4, {dInt(0x10203)}))
      .bytes(1, attr(6, {dFlt(13), dFlt(26), dFlt(52), dFlt(104), dFlt(208), dFlt(416)}))
      .bytes(1, attr(7, {dFlt(0.0006f), dFlt(0.0048f)}))
      .bytes(1, attr(8, {dInt(500)}))
      .bytes(1, attr(9, {dInt(25), dInt(240)}))
      .bytes(1, attr(11, {dPair(-19.6f, 19.6f), dPair(-156.9f, 156.9f)}))
      .bytes(1, attr(16, {dInt(0)}))
      .bytes(1, attr(21, {dBool(true)}))
      .bytes(1, attr(24, {dFlt(-156.9f), dFlt(156.9f)}));
    Attrs a;
    parseAttrs(ev.b.data(), ev.b.size(), &a);
    CHECK(a.name == "lsm6dso" && a.vendor == "STMicro" && a.type == "accel");
    CHECK(a.version == 0x10203);
    CHECK(a.rates.size() == 6);
    NEAR(a.rates.back(), 416, 1e-3);
    CHECK(a.resolutions.size() == 2 && a.fifoSize == 500);
    CHECK(a.activeCurrentUa.size() == 2 && a.activeCurrentUa[1] == 240);
    CHECK(a.ranges.size() == 2);
    NEAR(a.ranges[1].second, 156.9, 1e-3);
    CHECK(a.streamType == kStreaming && a.physical);
    CHECK(a.hasSelRange);
    NEAR(a.selRange.second, 156.9, 1e-3);

    W oc;
    oc.bytes(1, attr(16, {dInt(1)})).bytes(1, attr(24, {dPair(0, 5)}));
    Attrs b;
    parseAttrs(oc.b.data(), oc.b.size(), &b);
    CHECK(b.streamType == kOnChange && b.hasSelRange);
    NEAR(b.selRange.second, 5, 1e-6);
}

static void testRates() {
    std::vector<float> rates = {13, 26, 52, 104, 208, 416};
    // SENSOR_DELAY_GAME 20 ms -> 50 Hz -> next supported 52
    auto r = mapRate(20000000, 0, rates, 2404, 1000000, true);
    NEAR(r.hz, 52, 1e-3);
    CHECK(r.batchUs == 0);
    // NORMAL 200 ms -> 5 Hz -> 13
    r = mapRate(200000000, 0, rates, 2404, 1000000, true);
    NEAR(r.hz, 13, 1e-3);
    // faster than minDelay: clamped to 1/2404us = 416 Hz
    r = mapRate(1000000, 0, rates, 2404, 1000000, true);
    NEAR(r.hz, 416, 1e-3);
    // batching: latency 1 s with a FIFO -> 1000000 us; without one -> 0
    r = mapRate(20000000, 1000000000, rates, 2404, 1000000, true);
    CHECK(r.batchUs == 1000000);
    r = mapRate(20000000, 1000000000, rates, 2404, 1000000, false);
    CHECK(r.batchUs == 0);
    // no rate list: exact
    r = mapRate(10000000, 0, {}, 5000, 1000000, false);
    NEAR(r.hz, 100, 1e-3);
    // slower than maxDelay: clamped to 1 Hz
    r = mapRate(5000000000LL, 0, {}, 5000, 1000000, false);
    NEAR(r.hz, 1, 1e-6);
}

static void testTime() {
    CHECK(ticksToNs(19200000, 19200000) == 1000000000);
    CHECK(ticksToNs(384000, 19200000) == 20000000);  // one 50 Hz period
    CHECK(ticksToNs(1278090769ULL, 19200000) == 66567227552LL);  // 66.567 s
    uint64_t big = 0xfffffffffffULL;  // no overflow on large counts
    CHECK(ticksToNs(big, 19200000) == (int64_t)((unsigned __int128)big * 1000000000 / 19200000));

    TimeSync t(19200000);
    CHECK(t.toBoottime(123) == 0);  // no pair yet: arrival (0)
    // counter at 100 s, boottime 130 s (30 s of suspend before the counter... whatever: an offset)
    t.update(1920000000ULL, 130000000000LL);
    CHECK(t.offsetNs() == 30000000000LL);
    // event 20 ms before the pair
    CHECK(t.toBoottime(1920000000ULL - 384000) == 130000000000LL - 20000000);
    // event "after" the pair (read jitter): clamped to the pair's boottime
    CHECK(t.toBoottime(1920000000ULL + 1000) == 130000000000LL);
    CHECK(t.toBoottime(0) == 130000000000LL);
}

static void testAxes() {
    AxisMap m;
    float in[3] = {1, 2, 3}, out[3];
    m.apply(in, out);
    CHECK(out[0] == 1 && out[1] == 2 && out[2] == 3);
    CHECK(m.parse("-y,+x,+z"));
    m.apply(in, out);
    CHECK(out[0] == -2 && out[1] == 1 && out[2] == 3);
    CHECK(!m.parse("+x,+x,+z"));
    CHECK(!m.parse("+x,+y"));
    CHECK(!m.parse("x,y,z"));
    CHECK(!m.parse("+x,+y,+z,"));
    // a failed parse keeps the last good map
    m.apply(in, out);
    CHECK(out[0] == -2);
}

static void testReceive() {
    int sv[2];
    CHECK(!socketpair(AF_UNIX, SOCK_DGRAM, 0, sv));
    // response 0x20: result 0 (TLV 0x02), client id (0x10), sns result 0 (0x11)
    std::vector<uint8_t> r = {2, 1, 0, 0x20, 0, 0, 0,
                              0x02, 4, 0, 0, 0, 0, 0,
                              0x10, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0,
                              0x11, 4, 0, 0, 0, 0, 0};
    r[5] = r.size() - 7;
    CHECK(write(sv[0], r.data(), r.size()) == (ssize_t)r.size());
    // jumbo indication 0x22: TLV 0x01 client id, TLV 0x02 u16 length + payload
    W ev; ev.flt(1, 1.f).flt(1, 2.f).flt(1, 3.f).u(2, 3);
    W ind; ind.bytes(1, suidMsg(Suid{7, 8})).bytes(2, event(1025, 42, ev.b));
    std::vector<uint8_t> q = {4, 0, 0, 0x22, 0, 0, 0, 0x01, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0};
    q.push_back(0x02);
    q.push_back((ind.b.size() + 2) & 0xff);
    q.push_back((ind.b.size() + 2) >> 8);
    q.push_back(ind.b.size() & 0xff);
    q.push_back(ind.b.size() >> 8);
    q.insert(q.end(), ind.b.begin(), ind.b.end());
    q[5] = (q.size() - 7) & 0xff;
    q[6] = (q.size() - 7) >> 8;
    CHECK(write(sv[0], q.data(), q.size()) == (ssize_t)q.size());

    QmiMessage m;
    CHECK(receiveQmi(sv[1], &m) && m.type == 2 && m.msgId == 0x20 && m.result == 0 && m.snsResult == 0);
    CHECK(receiveQmi(sv[1], &m) && m.type == 4 && m.msgId == 0x22 && m.payloads.size() == 1);
    Suid src;
    std::vector<RawEvent> evs;
    CHECK(parseIndication(m.payloads[0].data(), m.payloads[0].size(), &src, &evs) && src.lo == 7);
    Sample s;
    CHECK(evs.size() == 1 && decodeSensorEvent(evs[0].payload, evs[0].len, &s) && s.data[2] == 3.f);
    CHECK(!receiveQmi(sv[1], &m));
    close(sv[0]);
    close(sv[1]);
}

int main() {
    testRequests();  // first: the S1 example needs txn 1
    testIndication();
    testAttrs();
    testRates();
    testTime();
    testAxes();
    testReceive();
    printf("ssc_core_test: %d checks, %d failed\n", checks, fails);
    return fails ? 1 : 0;
}
