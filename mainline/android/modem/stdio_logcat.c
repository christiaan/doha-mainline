// doha on a mainline kernel (doha_android#184): send a daemon's stdout
// (info) and stderr (warning) to logcat, one entry per line, tagged with
// the program's name. Linked into rmtfs and tqftpserv as a
// constructor, so their sources stay as upstream has them. init gives a
// service /dev/null as stdio; its only alternative, stdio_to_kmsg, puts
// untagged lines into the kernel log.
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

#include <android/log.h>

struct stream {
	int fd;
	int prio;
	int target;
	int running;
	pthread_t thread;
};

static struct stream streams[2];

static void *pump(void *arg)
{
	const struct stream *s = arg;
	char buf[1024];
	size_t len = 0;

	for (;;) {
		ssize_t n = read(s->fd, buf + len, sizeof(buf) - 1 - len);

		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		len += n;

		char *start = buf, *nl;
		while ((nl = memchr(start, '\n', buf + len - start)) != NULL) {
			*nl = '\0';
			if (nl > start)
				__android_log_write(s->prio, getprogname(), start);
			start = nl + 1;
		}
		len -= start - buf;
		memmove(buf, start, len);
		// a line longer than the buffer: log what there is
		if (len == sizeof(buf) - 1) {
			buf[len] = '\0';
			__android_log_write(s->prio, getprogname(), buf);
			len = 0;
		}
	}
	// EOF: a last line without a newline
	if (len > 0) {
		buf[len] = '\0';
		__android_log_write(s->prio, getprogname(), buf);
	}
	return NULL;
}

static void redirect(struct stream *s, int target, int prio)
{
	int fds[2];

	if (pipe(fds) < 0)
		return;
	s->fd = fds[0];
	s->prio = prio;
	s->target = target;
	if (pthread_create(&s->thread, NULL, pump, s) != 0) {
		close(fds[0]);
		close(fds[1]);
		return;
	}
	s->running = 1;
	dup2(fds[1], target);
	close(fds[1]);
}

// At exit (a return from main, exit()): close the pipes' write ends and
// wait for the threads, so the last lines, often the error that made the
// daemon give up, reach logcat before the process is gone.
static void drain(void)
{
	int null = open("/dev/null", O_WRONLY | O_CLOEXEC);
	size_t i;

	fflush(stdout);
	fflush(stderr);
	for (i = 0; i < sizeof(streams) / sizeof(streams[0]); i++) {
		struct stream *s = &streams[i];

		if (!s->running)
			continue;
		if (null >= 0)
			dup2(null, s->target);
		else
			close(s->target);
		pthread_join(s->thread, NULL);
		s->running = 0;
	}
	if (null >= 0)
		close(null);
}

__attribute__((constructor)) static void stdio_logcat(void)
{
	struct stat st;

	// Only under init, which hands services /dev/null (1:3); run from a
	// shell the output stays where it goes.
	if (fstat(STDOUT_FILENO, &st) < 0 || !S_ISCHR(st.st_mode) ||
	    st.st_rdev != makedev(1, 3))
		return;
	redirect(&streams[0], STDOUT_FILENO, ANDROID_LOG_INFO);
	redirect(&streams[1], STDERR_FILENO, ANDROID_LOG_WARN);
	// stdout to a pipe is fully buffered: flush each line
	setvbuf(stdout, NULL, _IOLBF, 0);
	atexit(drain);
}
