/*
 * execshim.c - glibc exec bridge for OpenCode on Termux.
 *
 * OpenCode v2 starts its managed server by spawning:
 *
 *     [process.execPath, "serve", "--service", ...]
 *
 * This project starts the unmodified upstream binary through Termux's glibc
 * loader. In that setup process.execPath is the loader, so the child command
 * becomes:
 *
 *     ld-linux-aarch64.so.1 serve --service ...
 *
 * The loader treats "serve" as a program name and exits 127. This preloaded
 * glibc library recognises that exact command and inserts OPENCODE_BIN before
 * "serve". Every other exec passes through unchanged.
 *
 * LD_PRELOAD must not reach bionic children (git, rg, MCP servers, ...).
 * The constructor removes it from the current environment, and a rewritten
 * spawn receives a copy of envp without it.
 *
 * Build:
 *   zig cc -target aarch64-linux-gnu.2.17 -shared -fPIC -O2 -o execshim.so execshim.c
 *   zig cc -target x86_64-linux-gnu.2.17  -shared -fPIC -O2 -o execshim.so execshim.c
 *
 * SPDX-License-Identifier: MIT
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern char **environ;

static void log_event(const char *event) {
    const char *path = getenv("OPENCODE_SHIM_LOG");
    if (!path || !*path)
        return;
    FILE *fp = fopen(path, "a");
    if (!fp)
        return;
    fprintf(fp, "execshim: %s pid=%ld\n", event, (long)getpid());
    fclose(fp);
}

__attribute__((constructor)) static void shim_attach(void) {
    log_event("attached");
    /* This object is already mapped. Keep it out of future children. */
    unsetenv("LD_PRELOAD");
}

static int can_act_as_loader(const char *path) {
    static const char *const names[] = {
        "ld-linux-aarch64.so.1",
        "ld-linux-x86-64.so.2",
        "ld.so",
        NULL,
    };
    if (!path)
        return 0;
    const char *slash = strrchr(path, '/');
    const char *base = slash ? slash + 1 : path;
    for (size_t i = 0; names[i]; i++) {
        if (strcmp(base, names[i]) == 0)
            return 1;
    }
    return 0;
}

static int is_managed_server_spawn(const char *path, char *const argv[]) {
    return can_act_as_loader(path) && argv && argv[0] && argv[1] &&
           strcmp(argv[1], "serve") == 0;
}

/*
 * Return a replacement argv with OPENCODE_BIN inserted after the loader, or
 * NULL when this exec is not the managed-server spawn.
 */
static char **patched_argv(const char *path, char *const argv[]) {
    if (!is_managed_server_spawn(path, argv))
        return NULL;

    const char *binary = getenv("OPENCODE_BIN");
    if (!binary || !*binary)
        return NULL;

    size_t count = 0;
    while (argv[count])
        count++;

    /* [loader, binary, serve, ...] plus the trailing NULL. */
    char **out = calloc(count + 2, sizeof(*out));
    if (!out)
        return NULL;
    out[0] = argv[0];
    out[1] = (char *)binary;
    for (size_t i = 1; i <= count; i++)
        out[i + 1] = argv[i];
    return out;
}

/* Copy envp with LD_PRELOAD removed. Caller frees. */
static char **env_without_preload(char *const envp[]) {
    if (!envp)
        return NULL;

    size_t count = 0;
    while (envp[count])
        count++;

    char **out = calloc(count + 1, sizeof(*out));
    if (!out)
        return NULL;

    size_t kept = 0;
    for (size_t i = 0; i < count; i++) {
        if (strncmp(envp[i], "LD_PRELOAD=", 11) == 0)
            continue;
        out[kept++] = envp[i];
    }
    return out;
}

/*
 * The managed service is a glibc process. Give it the same guards as the
 * parent so it cannot bypass the local-only network policy. Bionic children
 * keep the filtered environment and are left to the OS firewall.
 */
static char **service_env(char *const envp[]) {
    char **out = env_without_preload(envp);
    if (!out)
        return NULL;

    const char *netlock = getenv("OPENCODE_NETLOCK");
    const char *shim = getenv("OPENCODE_SHIM");
    if ((!netlock || !*netlock) && (!shim || !*shim))
        return out;

    size_t count = 0;
    while (out[count])
        count++;

    char **grown = realloc(out, (count + 2) * sizeof(*grown));
    if (!grown)
        return out;

    static char preload[4096];
    if (netlock && *netlock && shim && *shim)
        snprintf(preload, sizeof(preload), "LD_PRELOAD=%s %s", netlock, shim);
    else if (netlock && *netlock)
        snprintf(preload, sizeof(preload), "LD_PRELOAD=%s", netlock);
    else
        snprintf(preload, sizeof(preload), "LD_PRELOAD=%s", shim);

    grown[count] = preload;
    grown[count + 1] = NULL;
    return grown;
}

typedef int (*exec_call)(const char *, char *const *, char *const *);
typedef int (*spawn_call)(pid_t *, const char *,
                          const posix_spawn_file_actions_t *,
                          const posix_spawnattr_t *, char *const *,
                          char *const *);

int execve(const char *path, char *const argv[], char *const envp[]) {
    static exec_call real_exec;
    if (!real_exec)
        real_exec = (exec_call)dlsym(RTLD_NEXT, "execve");

    char **replacement = patched_argv(path, argv);
    if (!replacement)
        return real_exec(path, argv, envp);

    log_event("patched service spawn");
    char **clean_env = service_env(envp);
    int result = real_exec(path, replacement, clean_env ? clean_env : envp);
    free(replacement);
    free(clean_env);
    return result;
}

int execvpe(const char *file, char *const argv[], char *const envp[]) {
    static exec_call real_exec;
    if (!real_exec)
        real_exec = (exec_call)dlsym(RTLD_NEXT, "execvpe");

    char **replacement = patched_argv(file, argv);
    if (!replacement)
        return real_exec(file, argv, envp);

    log_event("patched service spawn");
    char **clean_env = service_env(envp);
    int result = real_exec(file, replacement, clean_env ? clean_env : envp);
    free(replacement);
    free(clean_env);
    return result;
}

int posix_spawn(pid_t *pid, const char *path,
                const posix_spawn_file_actions_t *file_actions,
                const posix_spawnattr_t *attrp, char *const argv[],
                char *const envp[]) {
    static spawn_call real_spawn;
    if (!real_spawn)
        real_spawn = (spawn_call)dlsym(RTLD_NEXT, "posix_spawn");

    char **replacement = patched_argv(path, argv);
    if (!replacement)
        return real_spawn(pid, path, file_actions, attrp, argv, envp);

    log_event("patched service spawn");
    char **clean_env = service_env(envp);
    int result = real_spawn(pid, path, file_actions, attrp, replacement,
                            clean_env ? clean_env : envp);
    free(replacement);
    free(clean_env);
    return result;
}

int posix_spawnp(pid_t *pid, const char *file,
                 const posix_spawn_file_actions_t *file_actions,
                 const posix_spawnattr_t *attrp, char *const argv[],
                 char *const envp[]) {
    static spawn_call real_spawn;
    if (!real_spawn)
        real_spawn = (spawn_call)dlsym(RTLD_NEXT, "posix_spawnp");

    char **replacement = patched_argv(file, argv);
    if (!replacement)
        return real_spawn(pid, file, file_actions, attrp, argv, envp);

    log_event("patched service spawn");
    char **clean_env = service_env(envp);
    int result = real_spawn(pid, file, file_actions, attrp, replacement,
                            clean_env ? clean_env : envp);
    free(replacement);
    free(clean_env);
    return result;
}
