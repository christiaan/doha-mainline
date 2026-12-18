/*
 * Host tests of the camera HAL's checks (doha_android#239): buffers that don't
 * fit, sizes an app makes up, and where the size of a JPEG goes.
 * Built and run by run.sh.
 */
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <string.h>
#include <unistd.h>
#include <vector>

#include <libcamera/base/log.h>
#include <libcamera/stream.h>

#include "buffer_layout.h"
#include "camera_buffer.h"
#include "jpeg/encoder_libjpeg.h"
#include "jpeg/exif.h"
#include "request_checks.h"

using namespace libcamera;

LOG_DEFINE_CATEGORY(HAL)
LOG_DEFINE_CATEGORY(JPEG)
namespace libcamera {
LOG_DEFINE_CATEGORY(V4L2)
}

static int failures;
#define CHECK(c)                                                         \
	do {                                                             \
		if (!(c)) {                                              \
			printf("FAILED: line %d: %s\n", __LINE__, #c);   \
			failures++;                                      \
		}                                                        \
	} while (0)

/* A gralloc handle as minigbm makes it: 3 fds used of 5, the rest are ints */
struct Handle {
	std::vector<int> store = std::vector<int>(sizeof(native_handle_t) / sizeof(int) + 40, 0);
	native_handle_t *h = reinterpret_cast<native_handle_t *>(store.data());

	Handle(int fd, uint32_t width, uint32_t height, uint32_t stride0,
	       uint32_t stride1 = 0, uint32_t offset1 = 0)
	{
		h->version = sizeof(native_handle_t);
		h->numFds = 3;
		h->numInts = 37;
		h->data[0] = h->data[1] = h->data[2] = fd;
		h->data[5] = stride0;
		h->data[6] = stride1;
		h->data[10] = offset1;
		h->data[18] = width;
		h->data[19] = height;
		h->data[26] = 0xabcddcba;
	}
};

static void testLayout()
{
	const Size size(1920, 1080);
	std::vector<PlaneLayout> planes;
	/* what minigbm's msm backend makes of it */
	const uint32_t uv = 1920 * 1088;
	const uint64_t length = uv + 1920 * 544 + 12288;

	Handle good(0, 1920, 1080, 1920, 1920, uv);
	CHECK(bufferLayout(*good.h, length, formats::NV12, size, &planes) == 0);
	CHECK(planes.size() == 2 && planes[0].size == 1920 * 1080 &&
	      planes[1].offset == uv && planes[1].size == 1920 * 540);

	/* exactly big enough, and one byte less */
	CHECK(!bufferLayout(*good.h, uv + 1920 * 540, formats::NV12, size, &planes));
	CHECK(bufferLayout(*good.h, uv + 1920 * 540 - 1, formats::NV12, size, &planes));
	CHECK(planes.empty());

	/* for another size, rows too short, planes over each other, no rows */
	CHECK(bufferLayout(*Handle(0, 1280, 720, 1920, 1920, uv).h, length, formats::NV12, size, &planes));
	CHECK(bufferLayout(*Handle(0, 1920, 1080, 1919, 1920, uv).h, length, formats::NV12, size, &planes));
	CHECK(bufferLayout(*Handle(0, 1920, 1080, 1920, 1024, uv).h, length, formats::NV12, size, &planes));
	CHECK(bufferLayout(*Handle(0, 1920, 1080, 1920, 1920, 4096).h, length, formats::NV12, size, &planes));
	CHECK(bufferLayout(*Handle(0, 1920, 1080, 0, 0, uv).h, length, formats::NV12, size, &planes));
	/* these wrap in 32 bits: 0x800000 * 1080, an offset near 4 GiB */
	CHECK(bufferLayout(*Handle(0, 1920, 1080, 0x80000000, 1920, uv).h, length, formats::NV12, size, &planes));
	CHECK(bufferLayout(*Handle(0, 1920, 1080, 1920, 1920, 0xffffff00).h, length, formats::NV12, size, &planes));

	/* not minigbm's: packed, or refused */
	Handle other(0, 0, 0, 0);
	other.h->data[26] = 0;
	CHECK(!bufferLayout(*other.h, 1920 * 1080 * 3 / 2, formats::NV12, size, &planes));
	CHECK(planes[1].offset == 1920 * 1080);
	CHECK(bufferLayout(*other.h, 1920 * 1080 * 3 / 2 - 1, formats::NV12, size, &planes));
	other.h->numFds = 0;
	CHECK(bufferLayout(*other.h, 1920 * 1080 * 3 / 2, formats::NV12, size, &planes));

	/* a JPEG's buffer has the bytes Android asked for, not its pages */
	Handle blob(0, 300001, 1, 300032);
	CHECK(!bufferLayout(*blob.h, 303104, formats::MJPEG, { 640, 480 }, &planes));
	CHECK(planes.size() == 1 && planes[0].size == 300001);
	CHECK(bufferLayout(*blob.h, 300000, formats::MJPEG, { 640, 480 }, &planes));
	CHECK(bufferLayout(*Handle(0, 640, 480, 640).h, 1 << 20, formats::MJPEG, { 640, 480 }, &planes));
}

/* CameraBuffer itself, on real memory */
static void testBuffer()
{
	const int fd = memfd_create("buffer", 0);
	CHECK(!ftruncate(fd, 4096 * 100));

	Handle small(fd, 1920, 1080, 1920, 1920, 1920 * 1088);
	CameraBuffer bad(small.h, formats::NV12, { 1920, 1080 }, PROT_READ | PROT_WRITE);
	CHECK(!bad.isValid());
	CHECK(bad.plane(0).empty());

	Handle fits(fd, 320, 240, 384, 384, 384 * 256);
	CameraBuffer good(fits.h, formats::NV12, { 320, 240 }, PROT_READ | PROT_WRITE);
	CHECK(good.isValid());
	CHECK(good.numPlanes() == 2 && good.stride(0) == 384);
	CHECK(good.plane(1).size() == 384 * 120);
	CHECK(good.plane(1).data() == good.plane(0).data() + 384 * 256);

	Handle blob(fd, 300001, 1, 300032);
	CameraBuffer jpeg(blob.h, formats::MJPEG, { 640, 480 }, PROT_READ | PROT_WRITE);
	CHECK(jpeg.isValid() && jpeg.numPlanes() == 1);
	CHECK(jpeg.plane(0).size() == 300001);
	close(fd);
}

static void testRequest()
{
	const std::vector<int32_t> offered{ 0, 0, 160, 90, 160, 120 };
	CHECK(isListedSize(offered, 160, 120));
	CHECK(isListedSize(offered, 0, 0));
	CHECK(!isListedSize(offered, 90, 160));
	CHECK(!isListedSize(offered, 161, 121));
	CHECK(!isListedSize(offered, 1, 1));
	CHECK(!isListedSize(offered, 65536, 65536));
	CHECK(!isListedSize(offered, -160, -120));
	CHECK(!isListedSize({}, 0, 0));
	CHECK(nv12Size(65536, 65536) == 6442450944u);

	const double good[] = { 52.1, 5.2, 3 }, nan[] = { NAN, 5.2, 3 },
		     far[] = { 52.1, 1e300, 3 };
	CHECK(isGpsLocation(good));
	CHECK(!isGpsLocation(nan));
	CHECK(!isGpsLocation(far));
	CHECK(!isGpsLocation({ good, 2 }));
}

static void testEncoder()
{
	const Size size(160, 120);
	std::vector<uint8_t> nv12(nv12Size(size.width, size.height));
	srand(1);
	for (uint8_t &b : nv12)
		b = rand();
	const std::vector<std::span<uint8_t>> planes{
		{ nv12.data(), 160 * 120 }, { nv12.data() + 160 * 120, 160 * 60 }
	};

	StreamConfiguration cfg;
	cfg.size = size;
	cfg.pixelFormat = formats::NV12;
	cfg.stride = 160;
	EncoderLibJpeg encoder;
	CHECK(!encoder.configure(cfg));

	/* guard bytes behind the room it gets */
	std::vector<uint8_t> out(100000, 0xa5);
	const int size95 = encoder.encode(planes, std::span(out).first(60000), {}, 95);
	CHECK(size95 > 10000 && size95 < 60000);
	CHECK(out[0] == 0xff && out[1] == 0xd8 && out[size95 - 1] == 0xd9);

	std::fill(out.begin(), out.end(), 0xa5);
	CHECK(encoder.encode(planes, std::span(out).first(5000), {}, 95) == -ENOSPC);
	CHECK(out[5000] == 0xa5);

	/* the encoder still works after that, at any quality an app can send */
	for (int quality = 0; quality < 256; quality += 5)
		CHECK(encoder.encode(planes, out, {}, quality) > 0);

	/* too much EXIF is left out; libjpeg would end the process */
	std::vector<uint8_t> exif(70000);
	CHECK(encoder.encode(planes, out, exif, 95) == size95);
}

static void testExif()
{
	for (int64_t time : { INT64_MIN, int64_t(-1), int64_t(0), int64_t(1) << 40, INT64_MAX }) {
		Exif exif;
		exif.setGPSDateTimestamp(time);
		const double edge[] = { -90, 180, 1e6 };
		exif.setGPSLocation(edge);
		exif.setGPSMethod(std::string(kMaxGpsMethod, 'x'));
		CHECK(exif.generate() == 0);
		CHECK(exif.data().size() > 0 && exif.data().size() < 2000);
	}
}

int main()
{
	testLayout();
	testBuffer();
	testRequest();
	testEncoder();
	testExif();
	printf("%s\n", failures ? "FAILED" : "ok: all camera HAL checks");
	return failures != 0;
}
