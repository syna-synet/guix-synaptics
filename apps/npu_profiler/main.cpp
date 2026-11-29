/*
 * NPU Profiler — Synaptics SR200 (SR257 RDK), CM85 core
 *
 * Loads a TORQ VMFB model onto the SyNPU and produces profiling metrics:
 *   - model:   embedded (mbv2 / add) or read from a microSD card
 *   - metrics: per-inference latency (min/max/mean/std/p50/p90/p99),
 *              model load time, throughput, in a single-line JSON report
 *              on the CM85 console (LP UART0)
 *
 * microSD card layout (written by host/make_card_image.py):
 *   LBA 0:  header (magic "SNYP", model_len, input_len, model_lba,
 *           input_lba, name[44])
 *   model:  at model_lba (VMFB bytes)
 *   input:  at input_lba (raw input tensor bytes; optional)
 *
 * Shell usage:
 *   prof model <mbv2|add|sd>   load a model
 *   prof recv <len> <name> [crc]    stream model over console, load it
 *   prof recvinput <len> [crc]  stream input tensor over console
 *   prof input <synth|card>    fill the input tensor
 *   prof runs <n>              timed runs (1..CONFIG_NPU_PROFILER_MAX_RUNS)
 *   prof warmup <n>            un-timed warmup runs
 *   prof go                    run the profile, print JSON report
 *   prof dump [all|<idx>]      stream output tensor bytes over console
 *   prof status                current state
 */

#include <zephyr/kernel.h>
#include <zephyr/logging/log.h>
#include <zephyr/shell/shell.h>
#include <zephyr/shell/shell_uart.h>
#include <zephyr/sys/cbprintf.h>
#include <zephyr/sys/util.h>
#include <zephyr/sd/mmc.h>
#include <zephyr/devicetree.h>
#include <zephyr/drivers/uart.h>

#include <cmath>
#include <cinttypes>
#include <cstring>

#include "emmc_loader.h"
#include "torq/network.hpp"

LOG_MODULE_REGISTER(npu_profiler, CONFIG_NPU_PROFILER_LOG_LEVEL);

#if defined(IREE_HAL_HEAP_BUFFER_ALIGNMENT)
#define PROF_INPUT_ALIGNMENT IREE_HAL_HEAP_BUFFER_ALIGNMENT
#else
#define PROF_INPUT_ALIGNMENT 64U
#endif

/* --------------------------- embedded models ---------------------------- */

#if CONFIG_NPU_PROFILER_EMBED_MBV2
static const uint8_t prof_model_mbv2[] __aligned(PROF_INPUT_ALIGNMENT) = {
#include <model_mbv2.inc>
};
#endif

#if CONFIG_NPU_PROFILER_EMBED_FACE
static const uint8_t prof_model_face[] __aligned(PROF_INPUT_ALIGNMENT) = {
#include <model_face.inc>
};
#endif

#if CONFIG_NPU_PROFILER_EMBED_ADD
static const uint8_t prof_model_add[] __aligned(PROF_INPUT_ALIGNMENT) = {
#include <model_add.inc>
};
#endif

/* ------------------------------ SD layout ------------------------------- */

#define SD_MAGIC      0x504E5953U  /* "SNYP" little-endian */
#define SD_SECTOR_SZ  512U

struct prof_sd_header {
	uint32_t magic;
	uint32_t model_len;
	uint32_t input_len;
	uint32_t model_lba;
	uint32_t input_lba;
	char     name[44];
} __packed;

/* -------------------------------- state --------------------------------- */

enum class ModelSrc { None, Face, Mbv2, Add, Sd, Recv };

static torq::Network g_network;  /* sync inference mode */

struct profile_results {
	bool     valid;
	int      ok_runs;
	int      fail_runs;
	uint64_t min_ns, max_ns, p50_ns, p90_ns, p99_ns;
	double   mean_ns, std_ns;
	double   total_ms;
};

static struct {
	ModelSrc         src;
	const char      *model_name;
	char             model_name_static[48];
	size_t           model_bytes;
	uint64_t         load_ns;
	uint64_t         input_ns;
	bool             input_from_card;
	bool             input_from_file;
	int              warmup;
	int              runs;
	profile_results  res;
} st = {
	.warmup = CONFIG_NPU_PROFILER_DEFAULT_WARMUP,
	.runs   = CONFIG_NPU_PROFILER_DEFAULT_RUNS,
};

static uint64_t prof_runs_ns[CONFIG_NPU_PROFILER_MAX_RUNS];
static uint64_t prof_sorted_ns[CONFIG_NPU_PROFILER_MAX_RUNS];

static uint64_t prof_ns_to_hz_scale(void)
{
	/* Approximate cycle counter frequency in Hz (derived from k_cyc_to_ns64). */
	uint64_t ns_1e6 = k_cyc_to_ns_ceil64(1000000ULL);

	return ns_1e6 ? (1000000ULL * 1000000ULL) / ns_1e6 : 0;
}

/* ---------------------------- model loading ----------------------------- */

static int prof_load_from_bytes(const char *name, const void *data, size_t size)
{
	uint64_t t0 = k_cycle_get_64();

	if (!g_network.load_model(data, size)) {
		LOG_ERR("load_model(%s, %zu) failed", name, size);
		return -EINVAL;
	}

	st.load_ns = k_cyc_to_ns_ceil64(k_cycle_get_64() - t0);
	st.model_name = name;
	st.model_bytes = size;
	LOG_INF("model '%s' loaded: %zu bytes in %u ms",
		name, size, (uint32_t)(st.load_ns / 1000000ULL));
	return 0;
}

static int prof_load_embedded(const char *sel)
{
#if CONFIG_NPU_PROFILER_EMBED_FACE
	if (!strcmp(sel, "face")) {
		st.src = ModelSrc::Face;
		return prof_load_from_bytes("face_1x320x320x1_i8",
					   prof_model_face, sizeof(prof_model_face));
	}
#endif
#if CONFIG_NPU_PROFILER_EMBED_MBV2
	if (!strcmp(sel, "mbv2")) {
		st.src = ModelSrc::Mbv2;
		return prof_load_from_bytes("mbv2_1x224x224x3_i8",
					   prof_model_mbv2, sizeof(prof_model_mbv2));
	}
#endif
#if CONFIG_NPU_PROFILER_EMBED_ADD
	if (!strcmp(sel, "add")) {
		st.src = ModelSrc::Add;
		return prof_load_from_bytes("add_1x56x56x24_i8",
					   prof_model_add, sizeof(prof_model_add));
	}
#endif
	LOG_ERR("unknown embedded model '%s'", sel);
	return -ENOENT;
}

static int prof_load_sd(void)
{
	prof_sd_header hdr;
	uint8_t *model_buf;
	static char sd_model_name[48];
	int ret;

	ret = emmc_read_from_offset(&hdr, sizeof(hdr), 0, sizeof(hdr));
	if (ret != 0) {
		LOG_ERR("SD header read failed: %d", ret);
		return ret;
	}
	if (hdr.magic != SD_MAGIC) {
		LOG_ERR("bad SD header magic 0x%08x (expected 0x%08x) — "
			"run host/make_card_image.py on the PC",
			hdr.magic, SD_MAGIC);
		return -EBADMSG;
	}
	if (hdr.model_len == 0 || hdr.model_lba == 0) {
		LOG_ERR("invalid SD header (model_len=%u model_lba=%u)",
			hdr.model_len, hdr.model_lba);
		return -EBADMSG;
	}

	/* Read straight into the predictor's APSRAM model buffer (no staging
	 * copy): prepare_model_buffer() + load_prepared_model().
	 */
	model_buf = (uint8_t *)g_network.prepare_model_buffer(hdr.model_len);
	if (!model_buf) {
		LOG_ERR("prepare_model_buffer(%u) failed", hdr.model_len);
		return -ENOMEM;
	}

	uint64_t t0 = k_cycle_get_64();
	ret = emmc_read_from_offset(model_buf, hdr.model_len,
				 hdr.model_lba * SD_SECTOR_SZ, hdr.model_len);
	if (ret != 0) {
		LOG_ERR("SD model read failed: %d", ret);
		return ret;
	}
	uint64_t read_ns = k_cyc_to_ns_ceil64(k_cycle_get_64() - t0);

	if (!g_network.load_prepared_model(hdr.model_len)) {
		LOG_ERR("load_prepared_model(%u) failed", hdr.model_len);
		return -EINVAL;
	}

	st.src = ModelSrc::Sd;
	strncpy(sd_model_name, hdr.name, sizeof(sd_model_name) - 1);
	sd_model_name[sizeof(sd_model_name) - 1] = '\0';
	if (sd_model_name[0] == '\0') {
		strncpy(sd_model_name, "sd_model", sizeof(sd_model_name) - 1);
	}
	st.model_name = sd_model_name;
	st.model_bytes = hdr.model_len;
	st.input_from_card = (hdr.input_len != 0 && hdr.input_lba != 0);
	st.load_ns = k_cyc_to_ns_ceil64(k_cycle_get_64() - t0);
	LOG_INF("model '%s' from SD: %u bytes, read+load in %u ms (read %u ms)",
		st.model_name, hdr.model_len,
		(uint32_t)(st.load_ns / 1000000ULL),
		(uint32_t)(read_ns / 1000000ULL));
	return 0;
}

/* ------------------------------ input tensor ---------------------------- */

static void prof_fill_synthetic(void *buf, size_t n)
{
	uint8_t *p = (uint8_t *)buf;

	for (size_t i = 0; i < n; i++) {
		/* deterministic pseudo-random int8 pattern */
		p[i] = (uint8_t)(((i * 2654435761u) >> 16) ^ (i >> 8) ^ (i & 0xFF));
	}
}

static int prof_fill_input(bool from_card)
{
	if (g_network.inputs.empty()) {
		LOG_ERR("no input tensors (model not loaded?)");
		return -EINVAL;
	}
	torq::Tensor &in = g_network.inputs[0];
	size_t n = in.size();

	if (n == 0) {
		LOG_ERR("input tensor has zero size");
		return -EINVAL;
	}

	uint64_t t0 = k_cycle_get_64();
	int rc = 0;

	if (from_card) {
		/* read directly into the tensor's (auto-allocated) storage */
		prof_sd_header hdr;
		rc = emmc_read_from_offset(&hdr, sizeof(hdr), 0, sizeof(hdr));
		if (rc == 0 && hdr.input_len == n && hdr.input_lba != 0) {
			void *dst = in.data();

			if (!dst) {
				rc = -ENOMEM;
			} else {
				rc = emmc_read_from_offset(dst, n,
							  hdr.input_lba * SD_SECTOR_SZ, n);
			}
		} else if (rc == 0) {
			LOG_WRN("card input length mismatch (%u vs %zu); "
			   "falling back to synthetic input", hdr.input_len, n);
			from_card = false;
		}
	}
	if (!from_card || rc != 0) {
		void *dst = in.data();

		if (!dst) {
			rc = -ENOMEM;
		} else {
			prof_fill_synthetic(dst, n);
			rc = 0;
		}
	}
	if (rc == 0) {
		st.input_ns = k_cyc_to_ns_ceil64(k_cycle_get_64() - t0);
		st.input_from_card = from_card;
	}
	return rc;
}

/* ------------------------------- profiling ------------------------------ */

static int prof_percentile(int n, int pct)
{
	if (n <= 0) {
		return 0;
	}
	int idx = (n * pct) / 100;

	if (idx >= n) {
		idx = n - 1;
	}
	return idx;
}

static void prof_print_report(void)
{
	static char line[1200];
	const profile_results *r = &st.res;
	double fps = r->mean_ns > 0 ? (1e9 / r->mean_ns) : 0.0;

	int len = snprintf(line, sizeof(line),
		"{\"evt\":\"profiler\",\"board\":\"sr257_rdk\",\"core\":\"cm85\","
		"\"model\":\"%s\",\"src\":\"%s\","
		"\"model_bytes\":%zu,"
		"\"load_ms\":%u,"
		"\"input_ns\":%u,\"input\":\"%s\","
		"\"warmup\":%d,\"runs\":%d,\"ok\":%d,\"fail\":%d,"
		"\"min_us\":%.2f,\"max_us\":%.2f,\"mean_us\":%.2f,\"std_us\":%.2f,"
		"\"p50_us\":%.2f,\"p90_us\":%.2f,\"p99_us\":%.2f,"
		"\"throughput_fps\":%.2f,"
		"\"cpu_mhz\":%u,"
		"\"tick_hz\":%" PRIu64 "}",
		st.model_name,
		st.src == ModelSrc::Sd ? "sd" :
		st.src == ModelSrc::Recv ? "console" : "embedded",
		st.model_bytes,
		(uint32_t)(st.load_ns / 1000000ULL),
		(uint32_t)(st.input_ns / 1000ULL),
		st.input_from_file ? "file" :
		st.input_from_card ? "card" : "synthetic",
		st.warmup, st.runs, r->ok_runs, r->fail_runs,
		r->min_ns / 1000.0, r->max_ns / 1000.0, r->mean_ns / 1000.0,
		r->std_ns / 1000.0,
		r->p50_ns / 1000.0, r->p90_ns / 1000.0, r->p99_ns / 1000.0,
		fps,
		(unsigned)(DT_PROP(DT_NODELABEL(cpu0), clock_frequency) / 1000000ULL),
		prof_ns_to_hz_scale());

	/* single line, machine-parseable — print in chunks; the shell console
	 * has proven reliable for this path (LOG went missing once under
	 * concurrent tty readers) */
	if (len >= (int)sizeof(line)) {
		len = sizeof(line) - 1;
	}
	LOG_INF("PROFILER_JSON %.*s", len, line);
	{
		const struct shell *sh = shell_backend_uart_get_ptr();

		if (sh) {
			shell_print(sh, "PROFILER_JSON %.*s", len, line);
		}
	}

	LOG_INF("---- profiling summary ----");
	LOG_INF("model      : %s (%s, %zu bytes)", st.model_name,
		st.src == ModelSrc::Sd ? "microSD" : "embedded", st.model_bytes);
	LOG_INF("load time  : %u ms", (uint32_t)(st.load_ns / 1000000ULL));
	LOG_INF("runs       : %d ok / %d failed (warmup %d)",
		r->ok_runs, r->fail_runs, st.warmup);
	LOG_INF("latency us : min %.1f  mean %.1f  max %.1f  std %.1f",
		r->min_ns / 1000.0, r->mean_ns / 1000.0, r->max_ns / 1000.0,
		r->std_ns / 1000.0);
	LOG_INF("percentile : p50 %.1f  p90 %.1f  p99 %.1f",
		r->p50_ns / 1000.0, r->p90_ns / 1000.0, r->p99_ns / 1000.0);
	LOG_INF("throughput : %.2f inferences/s", fps);

	/* machine-readable output list (names/sizes for the host's dump
	 * parser); its own line so PROFILER_JSON stays stable */
	{
		static char ol[600];
		int olen = snprintf(ol, sizeof(ol), "[");
		const struct shell *sh = shell_backend_uart_get_ptr();

		for (size_t i = 0;
		     i < g_network.outputs.size() && i < 8 &&
		     olen < (int)sizeof(ol) - 64; i++) {
			olen += snprintf(ol + olen, sizeof(ol) - olen,
					"%s{\"name\":\"%s\",\"bytes\":%zu}",
					i ? "," : "",
					g_network.outputs[i].name().c_str(),
					g_network.outputs[i].size());
		}
		olen += snprintf(ol + olen, sizeof(ol) - olen, "]");
		if (sh) {
			shell_print(sh, "OUTPUTS_JSON %.*s", olen, ol);
		}
	}
}

static int prof_go(const struct shell *sh)
{
	ARG_UNUSED(sh);

	if (g_network.inputs.empty()) {
		shell_print(sh, "no model loaded — use: prof model <mbv2|add|sd>");
		return -ENODEV;
	}

	st.res.valid = false;
	int ok = 0;
	int fail = 0;

	/* warmup (NPU program load, cache effects, ...) */
	for (int i = 0; i < st.warmup; i++) {
		if (!g_network.predict()) {
			shell_print(sh, "warmup %d failed", i);
			fail++;
		}
	}

	uint64_t wall0 = k_cycle_get_64();
	for (int i = 0; i < st.runs; i++) {
		uint64_t t0 = k_cycle_get_64();
		bool good = g_network.predict();
		uint64_t t1 = k_cycle_get_64();

		if (!good) {
			fail++;
			if (fail < 5) {
				shell_print(sh, "run %d failed", i);
			}
			continue;
		}
		prof_runs_ns[ok] = k_cyc_to_ns_ceil64(t1 - t0);
		ok++;
		if ((i % 10) == 0) {
			shell_print(sh, "  %d/%d", i + 1, st.runs);
		}
	}
	uint64_t wall_ns = k_cyc_to_ns_ceil64(k_cycle_get_64() - wall0);

	if (ok == 0) {
		shell_print(sh, "all %d runs failed", st.runs);
		return -EIO;
	}

	/* stats */
	uint64_t minv = prof_runs_ns[0], maxv = prof_runs_ns[0];
	double sum = 0.0;

	for (int i = 0; i < ok; i++) {
		minv = MIN(minv, prof_runs_ns[i]);
		maxv = MAX(maxv, prof_runs_ns[i]);
		sum += (double)prof_runs_ns[i];
	}
	double mean = sum / ok;
	double var = 0.0;

	for (int i = 0; i < ok; i++) {
		double d = (double)prof_runs_ns[i] - mean;

		var += d * d;
		prof_sorted_ns[i] = prof_runs_ns[i];
	}
	var /= ok;

	/* insertion sort is fine for a few hundred samples */
	for (int i = 1; i < ok; i++) {
		uint64_t v = prof_sorted_ns[i];
		int j = i - 1;

		while (j >= 0 && prof_sorted_ns[j] > v) {
			prof_sorted_ns[j + 1] = prof_sorted_ns[j];
			j--;
		}
		prof_sorted_ns[j + 1] = v;
	}

	st.res.valid = true;
	st.res.ok_runs = ok;
	st.res.fail_runs = fail;
	st.res.min_ns = minv;
	st.res.max_ns = maxv;
	st.res.mean_ns = mean;
	st.res.std_ns = sqrt(var);
	st.res.p50_ns = prof_sorted_ns[prof_percentile(ok, 50)];
	st.res.p90_ns = prof_sorted_ns[prof_percentile(ok, 90)];
	st.res.p99_ns = prof_sorted_ns[prof_percentile(ok, 99)];
	st.res.total_ms = (double)wall_ns / 1e6;

	prof_print_report();
	return 0;
}

/* ------------------------- console model receiver -------------------------
 * 'prof recv <len> <name>' streams a VMFB over the console UART straight
 * into the predictor's APSRAM model buffer (no staging copy), then loads
 * it. Runs synchronously in the shell thread — this SoC's thread-wake
 * path faults (imprecise bus error), so no separate receiver thread.
 *
 * The dummy input is synthesized from the model's own tensor reflection,
 * so the requester never needs to specify input shapes.
 */

static const uint32_t crc32_tab[256] = {
	0x00000000, 0x77073096, 0xEE0E612C, 0x990951BA, 0x076DC419, 0x706AF48F,
	0xE963A535, 0x9E6495A3, 0x0EDB8832, 0x79DCB8A4, 0xE0D5E91E, 0x97D2D988,
	0x09B64C2B, 0x7EB17CBD, 0xE7B82D07, 0x90BF1D91, 0x1DB71064, 0x6AB020F2,
	0xF3B97148, 0x84BE41DE, 0x1ADAD47D, 0x6DDDE4EB, 0xF4D4B551, 0x83D385C7,
	0x136C9856, 0x646BA8C0, 0xFD62F97A, 0x8A65C9EC, 0x14015C4F, 0x63066CD9,
	0xFA0F3D63, 0x8D080DF5, 0x3B6E20C8, 0x4C69105E, 0xD56041E4, 0xA2677172,
	0x3C03E4D1, 0x4B04D447, 0xD20D85FD, 0xA50AB56B, 0x35B5A8FA, 0x42B2986C,
	0xDBBBC9D6, 0xACBCF940, 0x32D86CE3, 0x45DF5C75, 0xDCD60DCF, 0xABD13D59,
	0x26D930AC, 0x51DE003A, 0xC8D75180, 0xBFD06116, 0x21B4F4B5, 0x56B3C423,
	0xCFBA9599, 0xB8BDA50F, 0x2802B89E, 0x5F058808, 0xC60CD9B2, 0xB10BE924,
	0x2F6F7C87, 0x58684C11, 0xC1611DAB, 0xB6662D3D, 0x76DC4190, 0x01DB7106,
	0x98D220BC, 0xEFD5102A, 0x71B18589, 0x06B6B51F, 0x9FBFE4A5, 0xE8B8D433,
	0x7807C9A2, 0x0F00F934, 0x9609A88E, 0xE10E9818, 0x7F6A0DBB, 0x086D3D2D,
	0x91646C97, 0xE6635C01, 0x6B6B51F4, 0x1C6C6162, 0x856530D8, 0xF262004E,
	0x6C0695ED, 0x1B01A57B, 0x8208F4C1, 0xF50FC457, 0x65B0D9C6, 0x12B7E950,
	0x8BBEB8EA, 0xFCB9887C, 0x62DD1DDF, 0x15DA2D49, 0x8CD37CF3, 0xFBD44C65,
	0x4DB26158, 0x3AB551CE, 0xA3BC0074, 0xD4BB30E2, 0x4ADFA541, 0x3DD895D7,
	0xA4D1C46D, 0xD3D6F4FB, 0x4369E96A, 0x346ED9FC, 0xAD678846, 0xDA60B8D0,
	0x44042D73, 0x33031DE5, 0xAA0A4C5F, 0xDD0D7CC9, 0x5005713C, 0x270241AA,
	0xBE0B1010, 0xC90C2086, 0x5768B525, 0x206F85B3, 0xB966D409, 0xCE61E49F,
	0x5EDEF90E, 0x29D9C998, 0xB0D09822, 0xC7D7A8B4, 0x59B33D17, 0x2EB40D81,
	0xB7BD5C3B, 0xC0BA6CAD, 0xEDB88320, 0x9ABFB3B6, 0x03B6E20C, 0x74B1D29A,
	0xEAD54739, 0x9DD277AF, 0x04DB2615, 0x73DC1683, 0xE3630B12, 0x94643B84,
	0x0D6D6A3E, 0x7A6A5AA8, 0xE40ECF0B, 0x9309FF9D, 0x0A00AE27, 0x7D079EB1,
	0xF00F9344, 0x8708A3D2, 0x1E01F268, 0x6906C2FE, 0xF762575D, 0x806567CB,
	0x196C3671, 0x6E6B06E7, 0xFED41B76, 0x89D32BE0, 0x10DA7A5A, 0x67DD4ACC,
	0xF9B9DF6F, 0x8EBEEFF9, 0x17B7BE43, 0x60B08ED5, 0xD6D6A3E8, 0xA1D1937E,
	0x38D8C2C4, 0x4FDFF252, 0xD1BB67F1, 0xA6BC5767, 0x3FB506DD, 0x48B2364B,
	0xD80D2BDA, 0xAF0A1B4C, 0x36034AF6, 0x41047A60, 0xDF60EFC3, 0xA867DF55,
	0x316E8EEF, 0x4669BE79, 0xCB61B38C, 0xBC66831A, 0x256FD2A0, 0x5268E236,
	0xCC0C7795, 0xBB0B4703, 0x220216B9, 0x5505262F, 0xC5BA3BBE, 0xB2BD0B28,
	0x2BB45A92, 0x5CB36A04, 0xC2D7FFA7, 0xB5D0CF31, 0x2CD99E8B, 0x5BDEAE1D,
	0x9B64C2B0, 0xEC63F226, 0x756AA39C, 0x026D930A, 0x9C0906A9, 0xEB0E363F,
	0x72076785, 0x05005713, 0x95BF4A82, 0xE2B87A14, 0x7BB12BAE, 0x0CB61B38,
	0x92D28E9B, 0xE5D5BE0D, 0x7CDCEFB7, 0x0BDBDF21, 0x86D3D2D4, 0xF1D4E242,
	0x68DDB3F8, 0x1FDA836E, 0x81BE16CD, 0xF6B9265B, 0x6FB077E1, 0x18B74777,
	0x88085AE6, 0xFF0F6A70, 0x66063BCA, 0x11010B5C, 0x8F659EFF, 0xF862AE69,
	0x616BFFD3, 0x166CCF45, 0xA00AE278, 0xD70DD2EE, 0x4E048354, 0x3903B3C2,
	0xA7672661, 0xD06016F7, 0x4969474D, 0x3E6E77DB, 0xAED16A4A, 0xD9D65ADC,
	0x40DF0B66, 0x37D83BF0, 0xA9BCAE53, 0xDEBB9EC5, 0x47B2CF7F, 0x30B5FFE9,
	0xBDBDF21C, 0xCABAC28A, 0x53B39330, 0x24B4A3A6, 0xBAD03605, 0xCDD70693,
	0x54DE5729, 0x23D967BF, 0xB3667A2E, 0xC4614AB8, 0x5D681B02, 0x2A6F2B94,
	0xB40BBE37, 0xC30C8EA1, 0x5A05DF1B, 0x2D02EF8D,
};

static void crc32_update(uint32_t *crc, const uint8_t *p, size_t n)
{
	for (size_t i = 0; i < n; i++) {
		*crc = (*crc >> 8) ^ crc32_tab[(*crc ^ p[i]) & 0xFF];
	}
}

static void uart_drain(const struct device *dev)
{
	uint8_t scratch[64];
	int n;

	do {
		n = uart_fifo_read(dev, scratch, sizeof(scratch));
	} while (n > 0);
}

static const struct device *const console_dev = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

/* stream `len` bytes from the console into dst; verifies optional crc32.
 * Protocol: RX:READY <len> -> bytes -> RX:OK/RX:FAIL. Returns 0 on success.
 *
 * NOTE: the RX:* markers are protocol traffic, not diagnostics — they MUST
 * use shell_print. This image builds with no LOG backend (LOG_BACKEND_UART
 * unset), so LOG_INF/LOG_ERR are silently dropped and the host waits forever
 * for RX:READY (learned the hard way: the board sat in the RX busy-loop for
 * ~6.5 min while the host gave up at 30 s).
 */
static int console_stream(const struct shell *sh, uint8_t *dst, size_t len,
			  uint32_t crc_expect, bool have_crc)
{
	const uint32_t baud = DT_PROP(DT_CHOSEN(zephyr_console), current_speed);
	size_t got;
	uint64_t deadline;
	uint8_t chunk[256];
	uint32_t crc = 0xFFFFFFFFu;

	uart_irq_rx_disable(console_dev);
	uart_drain(console_dev);
	shell_print(sh, "RX:READY %zu", len);

	got = 0;
	deadline = k_uptime_get() + (uint64_t)len * 10 * 1000ULL / baud + 60000;
	while (got < len && k_uptime_get() < deadline) {
		int n = uart_fifo_read(console_dev, chunk, sizeof(chunk));

		if (n > 0) {
			uint32_t want = (uint32_t)MIN((size_t)n, len - got);

			memcpy(dst + got, chunk, want);
			crc32_update(&crc, chunk, want);
			got += want;
			if ((got & 0x3FFFF) == 0) {
				shell_print(sh, "RX:.. %zu/%zu", got, len);
			}
		} else {
			k_busy_wait(100);
		}
	}

	uart_drain(console_dev);
	uart_irq_rx_enable(console_dev);

	if (got < len) {
		shell_print(sh, "RX:FAIL -110 (got %u of %u)", (unsigned)got,
			    (unsigned)len);
		return -ETIMEDOUT;
	}
	crc ^= 0xFFFFFFFFu;
	if (have_crc && crc != crc_expect) {
		shell_print(sh, "RX:FAIL -23 (crc 0x%08x != expected 0x%08x)",
			    crc, crc_expect);
		return -EILSEQ;
	}
	shell_print(sh, "RX:OK %u crc=0x%08x", (unsigned)got, crc);
	return 0;
}

static int cmd_prof_prep(const struct shell *sh, size_t argc, char **argv)
{
	long len = (argc > 1) ? strtol(argv[1], NULL, 10) : 398113;
	uint8_t *buf;

	shell_print(sh, "prep: calling prepare_model_buffer(%ld)...", len);
	buf = static_cast<uint8_t *>(g_network.prepare_model_buffer(len));
	shell_print(sh, "prep: prepare_model_buffer(%ld) = %p", len, (void *)buf);
	return buf ? 0 : -ENOMEM;
}

static int cmd_prof_recv(const struct shell *sh, size_t argc, char **argv)
{
	long len;
	char name[48];
	uint8_t *buf;
	uint64_t t0;
	int rc;
	uint32_t crc_expect = 0;
	bool have_crc = false;

	if (argc < 3) {
		shell_print(sh, "usage: prof recv <len> <name> [crc32_hex]");
		return -EINVAL;
	}
	len = strtol(argv[1], NULL, 10);
	if (len <= 0 || len > 16 * 1024 * 1024) {
		shell_print(sh, "len must be 1..16777216");
		return -EINVAL;
	}
	strncpy(name, argv[2], sizeof(name) - 1);
	name[sizeof(name) - 1] = '\0';

	if (argc > 3) {
		crc_expect = (uint32_t)strtoul(argv[3], NULL, 16);
		have_crc = true;
	}

	buf = static_cast<uint8_t *>(g_network.prepare_model_buffer(len));
	if (!buf) {
		shell_print(sh, "prepare_model_buffer(%ld) failed", len);
		return -ENOMEM;
	}

	rc = console_stream(sh, buf, (size_t)len, crc_expect, have_crc);
	if (rc != 0) {
		return rc;
	}

	t0 = k_cycle_get_64();
	if (!g_network.load_prepared_model((size_t)len)) {
		shell_print(sh, "RX:FAIL -22 (load_prepared_model failed)");
		return -EINVAL;
	}
	st.src = ModelSrc::Recv;
	strncpy(st.model_name_static, name, sizeof(st.model_name_static) - 1);
	st.model_name = st.model_name_static;
	st.model_bytes = (size_t)len;
	st.input_from_card = false;
	st.load_ns = k_cyc_to_ns_ceil64(k_cycle_get_64() - t0);
	st.input_from_file = false;
	shell_print(sh, "RX:OK model %u load_ms=%u", (unsigned)st.model_bytes,
		    (unsigned)(st.load_ns / 1000000ULL));

	/* dummy input straight from the model's own tensor reflection */
	if (prof_fill_input(false) != 0) {
		shell_print(sh, "RX:WARN input fill failed");
		return -EIO;
	}
	shell_print(sh, "input ready (synthetic, %zu bytes)",
		    g_network.inputs[0].size());
	return 0;
}

static int cmd_prof_recvinput(const struct shell *sh, size_t argc, char **argv)
{
	long len;
	uint32_t crc_expect = 0;
	bool have_crc = false;
	uint8_t *dst;
	size_t expect;
	int rc;

	if (argc < 2) {
		shell_print(sh, "usage: prof recvinput <len> [crc32_hex]");
		return -EINVAL;
	}
	if (g_network.inputs.empty()) {
		shell_print(sh, "load a model first (prof model ... / prof recv ...)");
		return -ENODEV;
	}
	expect = g_network.inputs[0].size();
	len = strtol(argv[1], NULL, 10);
	if (len != (long)expect) {
		shell_print(sh, "input size %ld != tensor size %zu", len, expect);
		return -EINVAL;
	}
	if (argc > 2) {
		crc_expect = (uint32_t)strtoul(argv[2], NULL, 16);
		have_crc = true;
	}
	dst = static_cast<uint8_t *>(g_network.inputs[0].data());
	if (!dst) {
		shell_print(sh, "input tensor storage unavailable");
		return -ENOMEM;
	}

	rc = console_stream(sh, dst, expect, crc_expect, have_crc);
	if (rc != 0) {
		return rc;
	}
	st.input_from_file = true;
	st.input_from_card = false;
	shell_print(sh, "RX:OK input %zu bytes (source: file)", expect);
	return 0;
}

/* --------------------------- console output dump -------------------------
 * 'prof dump [all|<idx>]' streams the output tensor bytes over the console
 * so the host gets the chip's REAL output values (for a model run with
 * provided sample input, these are the deterministic inference results):
 *
 *   OUT:BEGIN <idx> <name> <len> <crc32_hex> \r
 *   <len raw bytes>
 *   OUT:END <idx> \r
 *
 * Raw bytes go out with uart_poll_out; no markers are interleaved inside
 * the stream (the host reads exactly <len> bytes between BEGIN and END).
 * Runs synchronously in the shell thread, like the receiver.
 */

static int prof_dump_one(const struct shell *sh, size_t idx)
{
	/* non-const ref: Tensor::data() (allocation overload) is non-const */
	torq::Tensor &out = g_network.outputs[idx];
	const uint8_t *data = (const uint8_t *)out.data();
	size_t len = out.size();
	uint32_t crc;

	if (!data || len == 0) {
		shell_print(sh, "output %u has no data (run prof go first)",
			    (unsigned)idx);
		return -ENODATA;
	}
	crc = 0xFFFFFFFFu;
	crc32_update(&crc, data, len);
	crc ^= 0xFFFFFFFFu;

	shell_print(sh, "OUT:BEGIN %u %s %u 0x%08x", (unsigned)idx,
		    out.name().c_str(), (unsigned)len, crc);
	for (size_t off = 0; off < len; off++) {
		uart_poll_out(console_dev, data[off]);
	}
	shell_print(sh, "OUT:END %u", (unsigned)idx);
	return 0;
}

static int cmd_prof_dump(const struct shell *sh, size_t argc, char **argv)
{
	if (g_network.outputs.empty()) {
		shell_print(sh, "no outputs (load a model first)");
		return -ENODATA;
	}
	int rc = 0;

	if (argc >= 2 && strcmp(argv[1], "all")) {
		long idx = strtol(argv[1], NULL, 10);

		if (idx < 0 || idx >= (long)g_network.outputs.size()) {
			shell_print(sh, "usage: prof dump [all|<idx 0..%d>]",
				    (int)(g_network.outputs.size() - 1));
			return -EINVAL;
		}
		if (prof_dump_one(sh, (size_t)idx) != 0) {
			rc = -EIO;
		}
	} else {
		for (size_t i = 0; i < g_network.outputs.size(); i++) {
			if (prof_dump_one(sh, i) != 0) {
				rc = -EIO;
			}
		}
	}
	return rc;
}

static int cmd_prof_model(const struct shell *sh, size_t argc, char **argv)
{
	if (argc < 2) {
		shell_print(sh, "usage: prof model <face|add|mbv2|sd>");
		return -EINVAL;
	}
	st.src = ModelSrc::None;
	g_network.unload_model();

	if (!strcmp(argv[1], "sd")) {
		return prof_load_sd() ? -EIO : 0;
	}
	return prof_load_embedded(argv[1]) ? -EIO : 0;
}

static int cmd_prof_input(const struct shell *sh, size_t argc, char **argv)
{
	bool from_card = (argc >= 2 && !strcmp(argv[1], "card"));
	int rc = prof_fill_input(from_card);

	if (rc == 0 && argc >= 2) {
		shell_print(sh, "input filled (%s)",
		    st.input_from_card ? "card" : "synthetic");
	}
	return rc ? -EIO : 0;
}

static int cmd_prof_runs(const struct shell *sh, size_t argc, char **argv)
{
	if (argc < 2) {
		shell_print(sh, "usage: prof runs <n>");
		return -EINVAL;
	}
	long n = strtol(argv[1], NULL, 10);

	if (n < 1 || n > CONFIG_NPU_PROFILER_MAX_RUNS) {
		shell_print(sh, "n must be 1..%d", CONFIG_NPU_PROFILER_MAX_RUNS);
		return -EINVAL;
	}
	st.runs = (int)n;
	shell_print(sh, "timed runs = %d", st.runs);
	return 0;
}

static int cmd_prof_warmup(const struct shell *sh, size_t argc, char **argv)
{
	if (argc < 2) {
		shell_print(sh, "usage: prof warmup <n>");
		return -EINVAL;
	}
	long n = strtol(argv[1], NULL, 10);

	if (n < 0 || n > 100) {
		return -EINVAL;
	}
	st.warmup = (int)n;
	shell_print(sh, "warmup runs = %d", st.warmup);
	return 0;
}

static int cmd_prof_status(const struct shell *sh, size_t argc, char **argv)
{
	ARG_UNUSED(argc);
	ARG_UNUSED(argv);

	if (st.src == ModelSrc::None || g_network.inputs.empty()) {
		shell_print(sh, "no model loaded");
		return 0;
	}
	shell_print(sh, "model : %s (%s, %zu bytes)", st.model_name,
		    st.src == ModelSrc::Sd ? "sd" :
		    st.src == ModelSrc::Recv ? "console" : "embedded",
		    st.model_bytes);
	shell_print(sh, "inputs: %zu  outputs: %zu",
		    g_network.inputs.size(), g_network.outputs.size());
	for (size_t i = 0; i < g_network.inputs.size() && i < 4; i++) {
		shell_print(sh, "  in[%zu]  %s size=%zu", i,
			    g_network.inputs[i].name().c_str(),
			    g_network.inputs[i].size());
	}
	for (size_t i = 0; i < g_network.outputs.size() && i < 4; i++) {
		shell_print(sh, "  out[%zu] %s size=%zu", i,
			    g_network.outputs[i].name().c_str(),
			    g_network.outputs[i].size());
	}
	shell_print(sh, "runs=%d warmup=%d", st.runs, st.warmup);
	if (st.res.valid) {
		shell_print(sh, "last  : mean %.1f us, fps %.2f",
			    st.res.mean_ns / 1000.0, 1e9 / st.res.mean_ns);
	}
	return 0;
}

static int cmd_prof(const struct shell *sh, size_t argc, char **argv)
{
	shell_print(sh, "NPU profiler. Subcommands:");
	shell_print(sh, "  model <face|add|mbv2|sd>  load model");
	shell_print(sh, "  recv <len> <name> [crc]   stream model over console");
	shell_print(sh, "  recvinput <len> [crc]     stream input tensor over console");
	shell_print(sh, "  input <synth|card>    fill input tensor");
	shell_print(sh, "  runs <n>              timed runs");
	shell_print(sh, "  warmup <n>            warmup runs");
	shell_print(sh, "  go                    profile + JSON report");
	shell_print(sh, "  dump [all|<idx>]    stream output tensors over console");
	shell_print(sh, "  status                show state");
	return 0;
}

SHELL_STATIC_SUBCMD_SET_CREATE(prof_sub,
	SHELL_CMD_ARG(model, NULL, "Load model: prof model <face|add|mbv2|sd>", cmd_prof_model, 2, 0),
	SHELL_CMD_ARG(recv, NULL, "Stream model via console: prof recv <len> <name> [crc]", cmd_prof_recv, 3, 2),
	SHELL_CMD_ARG(recvinput, NULL, "Stream input tensor: prof recvinput <len> [crc]", cmd_prof_recvinput, 2, 1),
	SHELL_CMD_ARG(prep, NULL, "Probe: prepare_model_buffer <len>", cmd_prof_prep, 1, 1),
	SHELL_CMD_ARG(input, NULL, "Fill input: prof input <synth|card>", cmd_prof_input, 1, 1),
	SHELL_CMD_ARG(runs, NULL, "Timed runs: prof runs <n>", cmd_prof_runs, 2, 0),
	SHELL_CMD_ARG(warmup, NULL, "Warmup runs: prof warmup <n>", cmd_prof_warmup, 2, 0),
	SHELL_CMD(go, NULL, "Run the profile and print the JSON report", prof_go),
	SHELL_CMD_ARG(dump, NULL, "Stream outputs via console: prof dump [all|<idx>]", cmd_prof_dump, 1, 1),
	SHELL_CMD(status, NULL, "Show profiler state", cmd_prof_status),
	SHELL_SUBCMD_SET_END,
);

SHELL_CMD_REGISTER(prof, &prof_sub, "NPU profiler commands", cmd_prof);

/* --------------------------------- main --------------------------------- */

static void cmd_print_status(void)
{
	if (st.src == ModelSrc::None || g_network.inputs.empty()) {
		LOG_INF("status: no model loaded");
		return;
	}
	LOG_INF("status: model %s (%s, %zu bytes), inputs %zu, outputs %zu",
		st.model_name, st.src == ModelSrc::Sd ? "sd" : "embedded",
		st.model_bytes, g_network.inputs.size(), g_network.outputs.size());
	LOG_INF("status: runs=%d warmup=%d | try 'prof go' to profile",
		st.runs, st.warmup);
}

int main(void)
{
	LOG_INF("NPU Profiler starting on CM85");
	LOG_INF("console: LP UART0 (FT4232H channel D)");

#if CONFIG_NPU_PROFILER_EMBED_MBV2
	int rc = prof_load_embedded("mbv2");
#elif CONFIG_NPU_PROFILER_EMBED_FACE
	int rc = prof_load_embedded("face");
#else
	int rc = prof_load_embedded("add");
#endif

	if (rc != 0) {
		LOG_ERR("default model load failed (%d)", rc);
	} else {
		rc = prof_fill_input(false);
		if (rc != 0) {
			LOG_ERR("input fill failed (%d)", rc);
		} else {
			if (!g_network.predict()) {
				LOG_ERR("sanity predict failed");
			} else {
				LOG_INF("sanity predict OK "
					"(outputs: %zu buffers)",
					g_network.outputs.size());
			}
		}
	}

	cmd_print_status();

	/* shell thread services 'prof' commands */
	while (true) {
		k_sleep(K_FOREVER);
	}
	return 0;
}
