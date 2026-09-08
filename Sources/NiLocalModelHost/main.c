#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static volatile sig_atomic_t stopped = 0;
static void stop_handler(int sig) { (void)sig; stopped = 1; }

// stdin is a lifetime pipe owned by Ni. Even an IMK crash closes it, so the
// model cannot remain orphaned and consume memory after its owner disappears.
int main(int argc, char **argv) {
    if (argc < 2) return 64;
    signal(SIGTERM, stop_handler);
    signal(SIGINT, stop_handler);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addclose(&actions, STDIN_FILENO);
    pid_t child = 0;
    int result = posix_spawn(&child, argv[1], &actions, NULL, &argv[1], environ);
    posix_spawn_file_actions_destroy(&actions);
    if (result != 0) { fprintf(stderr, "Unable to start local runtime: %d\n", result); return 70; }
    int status = 0;
    while (!stopped) {
        pid_t exited = waitpid(child, &status, WNOHANG);
        if (exited == child) return WIFEXITED(status) ? WEXITSTATUS(status) : 70;
        struct pollfd descriptor = { .fd = STDIN_FILENO, .events = POLLIN | POLLHUP };
        if (poll(&descriptor, 1, 200) > 0) {
            char buffer[16];
            if ((descriptor.revents & (POLLHUP | POLLERR)) || read(STDIN_FILENO, buffer, sizeof(buffer)) <= 0) break;
        }
    }
    kill(child, SIGTERM);
    for (int i = 0; i < 50; i++) {
        if (waitpid(child, &status, WNOHANG) == child) return 0;
        usleep(100000);
    }
    kill(child, SIGKILL);
    waitpid(child, &status, 0);
    return 0;
}
