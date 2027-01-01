/* What a test program starts in safaridriver's place inside the macOS machine.
 *
 * package:test starts the driver it is given and asks it for a session at once, seven times
 * 200 ms apart, and gives the run up when none gets through. In a busy machine safaridriver
 * takes about 2 s to listen. This program listens on the asked port first, which takes
 * milliseconds, then starts the real driver on a port of its own. A connection made
 * meanwhile waits in the kernel's queue; once the driver listens, bytes pass both ways as
 * they are. It ends its driver when it is ended, and ends with its driver's code when that
 * ends by itself; the driver's words are on this program's own stdout and stderr.
 *
 * Usage: safari_launch --port <port> [<word for the driver>...]
 * Env:
 *   SAFARI_LAUNCH_LIMIT   seconds the driver may take to listen (required;
 *                         macos-vm/guest_macos_setup.sh sets it)
 *   SAFARI_REAL_DRIVER    the driver to start (default safaridriver)
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PAIRS 32
#define ROOM 65536
#define TICK_MS 20
#define END_SECONDS 5   /* a driver that does not end in this time is killed */
#define DRAIN_SECONDS 1 /* what a driver that has ended had still said is passed on for this long */

/* One direction of a connection: what was read from one end and not yet written to the other. */
struct way {
  int from, to, ended, shut;
  size_t held, sent;
  char bytes[ROOM];
};

struct pair {
  int used;
  struct way there, back;
};

static struct pair pairs[PAIRS];
static volatile sig_atomic_t stop = 0;

static void on_signal(int number) { stop = number; }

static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}

static void nap(void) {
  struct timespec t = {0, TICK_MS * 1000000L};
  nanosleep(&t, NULL);
}

static void fatal(const char *what) {
  fprintf(stderr, "safari: %s: %s\n", what, strerror(errno));
  exit(1);
}

static struct sockaddr_in local(int port) {
  struct sockaddr_in at;
  memset(&at, 0, sizeof at);
  at.sin_family = AF_INET;
  at.sin_port = htons((unsigned short)port);
  at.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  return at;
}

static void set_flags(int fd) {
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
}

static int listen_on(int port) {
  struct sockaddr_in at = local(port);
  int one = 1, fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) fatal("no socket");
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  if (bind(fd, (struct sockaddr *)&at, sizeof at) || listen(fd, 128)) fatal("the asked port cannot be opened");
  set_flags(fd);
  return fd;
}

static int free_port(void) {
  struct sockaddr_in at = local(0);
  socklen_t size = sizeof at;
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0 || bind(fd, (struct sockaddr *)&at, sizeof at) || getsockname(fd, (struct sockaddr *)&at, &size))
    fatal("no free port for the driver");
  close(fd);
  return ntohs(at.sin_port);
}

static int connect_to(int port) {
  struct sockaddr_in at = local(port);
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  if (connect(fd, (struct sockaddr *)&at, sizeof at)) {
    close(fd);
    return -1;
  }
  return fd;
}

static void end_driver(pid_t driver) {
  double until = now() + END_SECONDS;
  kill(driver, SIGTERM);
  while (waitpid(driver, NULL, WNOHANG) == 0) {
    if (now() > until) {
      kill(driver, SIGKILL);
      waitpid(driver, NULL, 0);
      return;
    }
    nap();
  }
}

/* Moves what can be moved without waiting; -1 when the connection is broken. */
static int pump(struct way *w) {
  ssize_t n;
  if (!w->ended && w->held == w->sent) {
    n = read(w->from, w->bytes, ROOM);
    if (n > 0) {
      w->held = (size_t)n;
      w->sent = 0;
    } else if (n == 0) {
      w->ended = 1;
    } else if (errno != EAGAIN && errno != EINTR) {
      return -1;
    }
  }
  if (w->held > w->sent) {
    n = write(w->to, w->bytes + w->sent, w->held - w->sent);
    if (n > 0) w->sent += (size_t)n;
    else if (n < 0 && errno != EAGAIN && errno != EINTR) return -1;
  }
  if (w->ended && w->held == w->sent && !w->shut) {
    shutdown(w->to, SHUT_WR);
    w->shut = 1;
  }
  return 0;
}

static void open_pair(struct pair *p, int client, int server) {
  memset(p, 0, sizeof *p);
  p->used = 1;
  p->there.from = p->back.to = client;
  p->there.to = p->back.from = server;
}

static void close_pair(struct pair *p) {
  close(p->there.from);
  close(p->there.to);
  p->used = 0;
}

static struct pair *free_pair(void) {
  for (int i = 0; i < PAIRS; i++)
    if (!pairs[i].used) return &pairs[i];
  return NULL;
}

static short wants(const struct way *w, int reading) {
  if (reading) return !w->ended && w->held == w->sent ? POLLIN : 0;
  return w->held > w->sent ? POLLOUT : 0;
}

static void wait_for_bytes(int listener) {
  struct pollfd set[1 + 2 * PAIRS];
  nfds_t count = 0;
  if (listener >= 0) set[count++] = (struct pollfd){listener, POLLIN, 0};
  for (int i = 0; i < PAIRS; i++) {
    if (!pairs[i].used) continue;
    short client = wants(&pairs[i].there, 1) | wants(&pairs[i].back, 0);
    short server = wants(&pairs[i].back, 1) | wants(&pairs[i].there, 0);
    if (client) set[count++] = (struct pollfd){pairs[i].there.from, client, 0};
    if (server) set[count++] = (struct pollfd){pairs[i].there.to, server, 0};
  }
  poll(set, count, TICK_MS);
}

int main(int argc, char **argv) {
  int port = 0, words = 0;
  char **word = calloc((size_t)argc + 3, sizeof *word);
  const char *limit_word = getenv("SAFARI_LAUNCH_LIMIT");
  const char *real = getenv("SAFARI_REAL_DRIVER");
  double limit = limit_word ? atof(limit_word) : 0;
  if (!word) fatal("no memory");
  if (!real || !*real) real = "safaridriver";
  word[words++] = (char *)real;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--port") && i + 1 < argc) port = atoi(argv[++i]);
    else word[words++] = argv[i];
  }
  if (port <= 0 || limit <= 0) {
    fprintf(stderr, "safari: usage: safari_launch --port <port>, with SAFARI_LAUNCH_LIMIT set to the seconds the driver may take\n");
    return 2;
  }

  signal(SIGPIPE, SIG_IGN);
  signal(SIGTERM, on_signal);
  signal(SIGINT, on_signal);
  signal(SIGHUP, on_signal);

  int listener = listen_on(port);
  int back = free_port();
  char back_word[16];
  snprintf(back_word, sizeof back_word, "%d", back);
  word[words++] = "--port";
  word[words++] = back_word;

  pid_t driver = fork();
  if (driver < 0) fatal("the driver cannot be started");
  if (driver == 0) {
    signal(SIGPIPE, SIG_DFL);
    execvp(real, word);
    fprintf(stderr, "safari: %s cannot be started: %s\n", real, strerror(errno));
    _exit(127);
  }

  double began = now(), gone_at = 0;
  int ready = 0, code = 0;
  for (;;) {
    int status;
    if (stop) {
      if (!gone_at) end_driver(driver);
      return 128 + stop;
    }
    if (!gone_at && waitpid(driver, &status, WNOHANG) == driver) {
      code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
      gone_at = now();
      fprintf(stderr, "safari: %s ended by itself with code %d\n", real, code);
      if (!ready) return code;
    }
    if (gone_at && now() - gone_at > DRAIN_SECONDS) return code;
    if (!ready) {
      int probe = connect_to(back);
      if (probe >= 0) {
        close(probe);
        ready = 1;
      } else if (now() - began > limit) {
        fprintf(stderr, "safari: %s did not listen on port %d in %g s\n", real, back, limit);
        end_driver(driver);
        return 1;
      }
    }

    struct pair *room = ready && !gone_at ? free_pair() : NULL;
    wait_for_bytes(room ? listener : -1);
    if (room) {
      int client = accept(listener, NULL, NULL);
      if (client >= 0) {
        int server = connect_to(back);
        if (server < 0) {
          close(client);
        } else {
          set_flags(client);
          set_flags(server);
          open_pair(room, client, server);
        }
      }
    }
    for (int i = 0; i < PAIRS; i++) {
      struct pair *p = &pairs[i];
      if (!p->used) continue;
      if (pump(&p->there) || pump(&p->back) || (p->there.shut && p->back.shut)) close_pair(p);
    }
  }
}
