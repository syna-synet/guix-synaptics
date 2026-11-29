/*
 * sr200-guix-dev — SUID-root helper for the guix-zephyr SR200 flow.
 *
 * Adapted from /home/zacchae/.synaptics/zephyr/sr200-dev.c (west-agent
 * reference; same strict allowlist model).  Three modes:
 *
 *   sr200-guix-dev tty <ttyUSBn> [baud] [xmit]
 *       Relay between stdin/stdout and /dev/ttyUSBn (raw).  Device output
 *       always goes to stdout.  stdin content is DROPPED by default (capture
 *       + sentinel use); with the "xmit" argument, stdin is also forwarded
 *       to the device (command injection while another relay captures).
 *       After stdin hits EOF, keeps reading for 2 s of silence, then exits.
 *       Baud: 115200 (default) | 230400 | 921600
 *
 *   sr200-guix-dev exec <target> [args...]
 *       exec, as root, ONLY:
 *         - the astra-hosttool venv python running a whitelisted .py script, or
 *         - a whitelisted .sh script (kernel shebang).
 *
 *   sr200-guix-dev reset [n]
 *       FTDI JTAG-channel DTR/RTS pulse train (nSRST/nTRST).
 *
 * Build:    cc -O2 -Wall -o sr200-guix-dev.new tools/sr200-guix-dev.c
 * Install:  sr200-guix-dev install   (via the existing SUID copy), or
 *           chown root:root && chmod 4755 manually.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <sys/stat.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

#define TOOLS_DIR "/home/zacchae/.synaptics/zephyr/guix-synaptics-zephyr/tools"
#define PY "/home/zacchae/astra-hosttool/bin/python"

static const char *const EXEC_SCRIPTS[] = {
	/* my host-boot script (UART transport; boot my Guix-built image) */
	TOOLS_DIR "/hostboot-guix.sh",
	/* poll for the ROM's short post-power-on wait window, then hostboot */
	TOOLS_DIR "/wait-for-rom.sh",
	/* bounded raw capture of ttyUSB ports (see boot output) */
	TOOLS_DIR "/uart-capture.sh",
	/* FTDI mode switch (ftdi_sio unbind/bind for SPI<->UART) */
	TOOLS_DIR "/ftdi-modes.sh",
	/* FTDI MPSSE loopback diagnostic (no board needed) */
	TOOLS_DIR "/ftdi-loopback.py",
	/* USB-reset the FTDI (clear stuck MPSSE state) */
	TOOLS_DIR "/ftdi-reset.py",
	/* instrumented SPI ping test (per-second output sampling) */
	TOOLS_DIR "/spi-ping-test.sh",
	/* ROM SPI wait-window catcher (shell orchestrator) */
	TOOLS_DIR "/spi-catch.sh",
	/* ROM SPI version-read hammer (venv python) */
	TOOLS_DIR "/spi-catch.py",
	/* ROM catcher v2: ping hammer + apbl upload attempts */
	TOOLS_DIR "/spi-catch2.py",
	/* ROM catcher v2 orchestrator (catcher -> hostboot chain) */
	TOOLS_DIR "/spi-catch2.sh",
	/* bare SPI session to trigger+settle the ROM->APBL handoff */
	TOOLS_DIR "/apbl-settle.py",
	/* hold the CM85 console line open (write-only) between profiler jobs */
	TOOLS_DIR "/console-keeper.py",
	/* single-reader full run: capture + boot + profile in one session */
	TOOLS_DIR "/boot-profile.sh",
	/* kill stale root tty relays / orphaned boot-profile scripts */
	TOOLS_DIR "/kill-stuck.sh",
	/* my profiler console client (listen / probe / profile drivers) */
	"/home/zacchae/.synaptics/zephyr/guix-synaptics-zephyr/apps/npu_profiler/host/profiler_host.py",
	/* host-tool wrapper: cwd's syna_mcu_host_tool.py (venv python) */
	"/home/zacchae/astra-hosttool/bin/syna-host-tool",
	/* the sb_C hosttool kit entry point (first-flash reuse) */
	"/home/zacchae/.synaptics/zephyr/ws/build/npu_profiler_sb_C/out/apbl/hosttool/syna_mcu_host_tool.py",
	NULL,
};

static speed_t baud_of(const char *s)
{
	if (!s || !*s)
		return B115200;
	if (!strcmp(s, "115200"))
		return B115200;
	if (!strcmp(s, "230400"))
		return B230400;
	if (!strcmp(s, "921600"))
		return B921600;
	return 0;
}

static int tty_name_ok(const char *p)
{
	const char *n;

	if (!p || strncmp(p, "/dev/ttyUSB", 11))
		return 0;
	n = p + 11;
	if (!*n)
		return 0;
	while (*n) {
		if (*n < '0' || *n > '9')
			return 0;
		n++;
	}
	return (int)(n - (p + 11)) <= 2;
}

static void usage(void)
{
	fprintf(stderr,
		"usage: sr200-guix-dev tty <ttyUSBn> [115200|230400|921600] [xmit]\n"
		"       sr200-guix-dev exec <allowlisted-target> [args...]\n"
		"       sr200-guix-dev reset [n]\n"
		"       sr200-guix-dev install (SUID bootstrap: .new -> live)\n");
	exit(2);
}

static void do_tty(const char *path, speed_t baud, int xmit)
{
	struct termios old, t;
	char buf[4096];
	int fd, n, quiet_ms = 0, stdin_eof = 0, had_stdin_data = 0;

	fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (fd < 0) {
		fprintf(stderr, "open %s: %s\n", path, strerror(errno));
		exit(1);
	}

	if (tcgetattr(fd, &old) == 0) {
		t = old;
		cfmakeraw(&t);
		cfsetispeed(&t, baud);
		cfsetospeed(&t, baud);
		t.c_cc[VMIN] = 0;
		t.c_cc[VTIME] = 1;
		if (tcsetattr(fd, TCSANOW, &t) < 0)
			fprintf(stderr, "tcsetattr: %s\n", strerror(errno));
	}

	for (;;) {
		struct pollfd pf[2];
		int pr;

		pf[0].fd = 0;
		pf[0].events = stdin_eof ? 0 : POLLIN;
		pf[1].fd = fd;
		pf[1].events = POLLIN;
		pr = poll(pf, 2, 200);
		if (pr < 0 && errno != EINTR)
			break;

		if (!stdin_eof && (pf[0].revents & (POLLIN | POLLHUP))) {
			n = (int)read(0, buf, sizeof(buf));
			if (n <= 0)
				stdin_eof = 1;
			else {
				quiet_ms = 0;
				had_stdin_data = 1;
				/* xmit mode: forward stdin to the device (command
				 * injection); default mode drops it (the sentinel
				 * 'q' must not reach the board) */
				if (xmit && write(fd, buf, (size_t)n) < 0)
					break;
			}
		}
		if (pf[1].revents & POLLIN) {
			n = (int)read(fd, buf, sizeof(buf));
			if (n <= 0) {
				if (stdin_eof)
					break;
			} else {
				if (write(1, buf, (size_t)n) < 0)
					break;
				quiet_ms = 0;
			}
		}
		/* arm the silence-exit only when stdin carried data (probe mode);
		 * pure capture (stdin=/dev/null, immediate EOF, no data) runs
		 * until killed externally */
		if (stdin_eof && had_stdin_data) {
			quiet_ms += 200;
			if (quiet_ms >= 2000)
				break;
		}
	}

	tcsetattr(fd, TCSANOW, &old);
	close(fd);
}

/*
 * Bootstrap self-install: copy sr200-guix-dev.new over the live binary,
 * then force root:root + 4755.  Run from the existing SUID copy, which is
 * never recompiled.  Same trust model as the reference: the directory
 * owner (single-user box) can already sudo.
 */
static void do_install(void)
{
	const char *src = TOOLS_DIR "/sr200-guix-dev.new";
	const char *dst = TOOLS_DIR "/sr200-guix-dev";
	struct stat st;
	char buf[65536];
	int s, d, n;
	off_t left;

	if (geteuid() != 0) {
		fprintf(stderr, "install requires root (SUID)\n");
		exit(1);
	}
	s = open(src, O_RDONLY);
	if (s < 0) {
		fprintf(stderr, "open %s: %s\n", src, strerror(errno));
		exit(1);
	}
	if (fstat(s, &st) < 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 ||
	    st.st_size > (2 * 1024 * 1024)) {
		fprintf(stderr, "bad source %s\n", src);
		exit(1);
	}
	d = open(dst, O_WRONLY);
	if (d < 0) {
		/* the running installer IS dst -> ETXTBSY; unlink (the inode
		 * stays alive under us) and recreate */
		unlink(dst);
		d = open(dst, O_WRONLY | O_CREAT | O_TRUNC, 04755);
		if (d < 0) {
			fprintf(stderr, "open %s: %s\n", dst, strerror(errno));
			exit(1);
		}
	}
	if (ftruncate(d, st.st_size) < 0) {
		fprintf(stderr, "ftruncate: %s\n", strerror(errno));
		exit(1);
	}
	left = st.st_size;
	while (left > 0) {
		n = read(s, buf, sizeof(buf) < (size_t)left ? sizeof(buf) : (size_t)left);
		if (n <= 0) {
			fprintf(stderr, "read src: %s\n", strerror(errno));
			exit(1);
		}
		if (write(d, buf, n) != n) {
			fprintf(stderr, "write dst: %s\n", strerror(errno));
			exit(1);
		}
		left -= n;
	}
	if (fchown(d, 0, 0) < 0 || fchmod(d, 04755) < 0) {
		fprintf(stderr, "chown/chmod dst: %s\n", strerror(errno));
		exit(1);
	}
	close(s);
	close(d);
	unlink(src);
	printf("installed %s (root:root 4755, %d bytes)\n", dst, (int)st.st_size);
}

/*
 * Board reset via FTDI JTAG-channel (interface 0) DTR/RTS pulses — on
 * FT2232-style designs those lines drive nSRST/nTRST. dlopen libusb from
 * the guix store at runtime (no link-time dependency).
 */
typedef struct libusb_context libusb_context;
typedef struct libusb_device_handle libusb_device_handle;

static void do_reset(int pulses)
{
	DIR *store;
	struct dirent *de;
	char libpath[512];
	void *h;
	libusb_context *ctx;
	int (*libusb_init)(libusb_context **) = NULL;
	libusb_device_handle *(*open_vid_pid)(libusb_context *, uint16_t, uint16_t) = NULL;
	int (*ctl)(libusb_device_handle *, unsigned char, unsigned char, uint16_t, uint16_t,
		 unsigned char *, uint16_t, unsigned int) = NULL;
	int (*kd_active)(libusb_device_handle *, int) = NULL;
	int (*kd_detach)(libusb_device_handle *, int) = NULL;
	int (*kd_attach)(libusb_device_handle *, int) = NULL;
	void (*close_dev)(libusb_device_handle *) = NULL;
	void (*libusb_exit)(libusb_context *) = NULL;
	int i;

	h = NULL;
	store = opendir("/gnu/store");
	if (store) {
		while ((de = readdir(store)) != NULL) {
			if (strstr(de->d_name, "-libusb-1.0") == NULL)
				continue;
			snprintf(libpath, sizeof(libpath),
				 "/gnu/store/%s/lib/libusb-1.0.so.0", de->d_name);
			if (access(libpath, R_OK) == 0) {
				h = dlopen(libpath, RTLD_NOW | RTLD_LOCAL);
				if (h)
					break;
			}
		}
		closedir(store);
	}
	if (!h) {
		fprintf(stderr, "no usable libusb in /gnu/store\n");
		exit(1);
	}
	libusb_init = dlsym(h, "libusb_init");
	open_vid_pid = dlsym(h, "libusb_open_device_with_vid_pid");
	ctl = dlsym(h, "libusb_control_transfer");
	kd_active = dlsym(h, "libusb_kernel_driver_active");
	kd_detach = dlsym(h, "libusb_detach_kernel_driver");
	kd_attach = dlsym(h, "libusb_attach_kernel_driver");
	close_dev = dlsym(h, "libusb_close");
	libusb_exit = dlsym(h, "libusb_exit");
	if (!libusb_init || !open_vid_pid || !ctl || !close_dev || !libusb_exit) {
		fprintf(stderr, "libusb symbols missing\n");
		exit(1);
	}
	if (libusb_init(&ctx) != 0 || !ctx) {
		fprintf(stderr, "libusb_init failed\n");
		exit(1);
	}
	{
		libusb_device_handle *dev = open_vid_pid(ctx, 0x0403, 0x6011);

		if (!dev) {
			fprintf(stderr, "FTDI 0403:6011 not found\n");
			libusb_exit(ctx);
			exit(1);
		}
		if (kd_active && kd_active(dev, 0) == 1 && kd_detach)
			kd_detach(dev, 0);
		for (i = 0; i < pulses; i++) {
			int ifc;

			/* SIO_SET_MODEM_CTRL DTR|RTS on both interfaces:
			 * ifc 0 -> ch A(DTR)/B(RTS), ifc 1 -> ch C(DTR)/D(RTS) */
			for (ifc = 0; ifc <= 1; ifc++) {
				ctl(dev, 0x41, 0x01, (1 << 8) | 0x03, ifc, NULL, 0, 5000);
				usleep(60000);
				ctl(dev, 0x41, 0x01, (1 << 8) | 0x00, ifc, NULL, 0, 5000);
				usleep(60000);
			}
			fprintf(stderr, "pulse %d/%d\n", i + 1, pulses);
		}
		if (kd_active && kd_detach)
			kd_attach(dev, 0);
		close_dev(dev);
	}
	libusb_exit(ctx);
	printf("reset pulses sent (%d)\n", pulses);
}

/*
 * Exec a script while preserving setuid-root.  The kernel ignores the
 * setuid bit when it resolves a shebang itself, so read the interpreter
 * and exec it directly; the child inherits euid 0.  Handles absolute
 * interpreters, an optional single interpreter argument, and
 * `/usr/bin/env NAME'.
 */
static int exec_shebang_preserve_root(const char *target, int argc, char **argv)
{
	char buf[256];
	char *interp, *interp_arg;
	char *newargv[256];
	int fd, n, k, m;

	fd = open(target, O_RDONLY);
	if (fd < 0) {
		fprintf(stderr, "open %s: %s\n", target, strerror(errno));
		return 1;
	}
	n = (int)read(fd, buf, sizeof(buf) - 1);
	close(fd);

	if (n < 2 || buf[0] != '#' || buf[1] != '!') {
		interp = (char *)"/bin/sh";
		interp_arg = NULL;
	} else {
		char *p = buf + 2;
		char *q;

		buf[n] = 0;
		while (*p == ' ' || *p == '\t')
			p++;
		q = p;
		while (*q && *q != ' ' && *q != '\t' && *q != '\n' && *q != '\r')
			q++;
		*q = 0;
		interp = p;
		while (*q == ' ' || *q == '\t')
			q++;
		if (*q && *q != '\n' && *q != '\r') {
			char *r = q;

			while (*r && *r != '\n' && *r != '\r')
				r++;
			*r = 0;
			interp_arg = q;
		} else
			interp_arg = NULL;
	}

	/* /usr/bin/env NAME -> locate NAME in a fixed set of directories */
	{
		const char *base = strrchr(interp, '/');

		base = base ? base + 1 : interp;
		if (!strcmp(base, "env") && interp_arg) {
			static const char *const dirs[] = {
				"/run/current-system/profile/bin",
				"/usr/local/bin", "/usr/bin", "/bin", NULL
			};
			char cand[512];
			int d, found = 0;

			interp = NULL;
			for (d = 0; dirs[d]; d++) {
				snprintf(cand, sizeof(cand), "%s/%s", dirs[d], interp_arg);
				if (access(cand, X_OK) == 0) {
					interp = cand;
					found = 1;
					break;
				}
			}
			if (!found) {
				fprintf(stderr, "env interpreter %s not found\n", interp_arg);
				return 1;
			}
			interp_arg = NULL;
		}
	}

	m = 0;
	newargv[m++] = interp;
	if (interp_arg)
		newargv[m++] = interp_arg;
	/* bash/sh reset euid to the real uid on exec unless given -p;
	 * pass -p so the script keeps the root we inherited. */
	{
		const char *ib = strrchr(interp, '/');

		ib = ib ? ib + 1 : interp;
		if ((!strcmp(ib, "bash") || !strcmp(ib, "sh")) && m < 253)
			newargv[m++] = (char *)"-p";
	}
	newargv[m++] = (char *)target;
	for (k = 3; argv[k] && m < 254; k++)
		newargv[m++] = argv[k];
	newargv[m] = NULL;

	execv(interp, newargv);
	fprintf(stderr, "exec %s: %s\n", interp, strerror(errno));
	return 1;
}

int main(int argc, char **argv)
{
	if (argc < 2)
		usage();

	/* Full root identity (real + effective uid), like sudo: bash drops
	 * euid back to ruid at EVERY kernel shebang exec when the two
	 * differ, so a script tree exec'd from a plain setuid binary loses
	 * root at the first nested script.  With ruid == euid == 0 the
	 * whole allowlisted process tree keeps root. */
	if (geteuid() == 0 && setuid(0) < 0)
		fprintf(stderr, "warning: setuid(0): %s\n", strerror(errno));

	if (!strcmp(argv[1], "reset")) {
		int n = argc > 2 ? atoi(argv[2]) : 3;

		if (n < 1 || n > 16)
			n = 3;
		do_reset(n);
		return 0;
	}

	if (!strcmp(argv[1], "install")) {
		do_install();
		return 0;
	}

	if (!strcmp(argv[1], "tty")) {
		const char *path = argc > 2 ? argv[2] : NULL;
		speed_t baud = baud_of(argc > 3 ? argv[3] : NULL);
		int xmit = argc > 4 && !strcmp(argv[4], "xmit");

		if (!path || !tty_name_ok(path) || !baud)
			usage();
		do_tty(path, baud, xmit);
		return 0;
	}

	if (!strcmp(argv[1], "exec")) {
		const char *target = argc > 2 ? argv[2] : NULL;
		size_t len;
		char *newargv[256];
		int i, k;

		if (!target)
			usage();
		len = strlen(target);

		for (i = 0; EXEC_SCRIPTS[i]; i++) {
			if (strcmp(target, EXEC_SCRIPTS[i]))
				continue;

			if (len > 3 && !memcmp(target + len - 3, ".py", 3)) {
				/* run through the venv python */
				k = 0;
				newargv[k++] = (char *)PY;
				newargv[k++] = (char *)target;
				for (i = 3; argv[i] && k < 254; i++)
					newargv[k++] = argv[i];
				newargv[k] = NULL;
				execv(PY, newargv);
				fprintf(stderr, "exec %s: %s\n", PY, strerror(errno));
				return 1;
			} else {
				/* script: exec the shebang interpreter ourselves -- the
				 * kernel drops setuid when it resolves shebangs, which
				 * would lose the root we need for /dev/ttyUSB* */
				return exec_shebang_preserve_root(target, argc, argv);
			}
		}
		fprintf(stderr, "target not in allowlist: %s\n", target);
		return 2;
	}

	usage();
	return 0;
}
