/*
 * netlock.c - local-only network guard for OpenCode on Termux.
 *
 * Loaded with LD_PRELOAD alongside execshim.so. By default it allows only
 * loopback and Unix sockets. OT_ALLOW_HOSTS can add exact hostnames whose
 * resolved addresses are then allowed; OT_ALLOW_REMOTE=1 disables the guard
 * entirely (the launcher handles that by not loading this file).
 *
 * This is a process-level guard. Bionic child tools and the operating system
 * are outside its scope; use an OS firewall for a system-wide guarantee.
 *
 * SPDX-License-Identifier: MIT
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <ctype.h>
#include <dlfcn.h>
#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

#define MAX_ALLOWED_HOSTS 16
#define MAX_ALLOWED_ADDRS 64

static pthread_mutex_t guard = PTHREAD_MUTEX_INITIALIZER;
static char *allowed_hosts[MAX_ALLOWED_HOSTS];
static size_t allowed_host_count;
static int hosts_loaded;
static struct sockaddr_storage allowed_addrs[MAX_ALLOWED_ADDRS];
static size_t allowed_addr_count;

static void note(const char *event, const char *detail) {
    const char *path = getenv("OPENCODE_NETLOCK_LOG");
    if (!path || !*path)
        return;
    FILE *fp = fopen(path, "a");
    if (!fp)
        return;
    if (detail && *detail)
        fprintf(fp, "netlock: %s pid=%ld %s\n", event, (long)getpid(), detail);
    else
        fprintf(fp, "netlock: %s pid=%ld\n", event, (long)getpid());
    fclose(fp);
}

static void load_hosts_locked(void) {
    if (hosts_loaded)
        return;
    hosts_loaded = 1;

    const char *value = getenv("OT_ALLOW_HOSTS");
    if (!value || !*value)
        return;

    char *copy = strdup(value);
    if (!copy)
        return;

    char *save = NULL;
    for (char *token = strtok_r(copy, ",", &save); token;
         token = strtok_r(NULL, ",", &save)) {
        while (*token && isspace((unsigned char)*token))
            token++;
        char *end = token + strlen(token);
        while (end > token && isspace((unsigned char)end[-1]))
            *--end = '\0';
        if (!*token || allowed_host_count >= MAX_ALLOWED_HOSTS)
            continue;
        allowed_hosts[allowed_host_count] = strdup(token);
        if (allowed_hosts[allowed_host_count])
            allowed_host_count++;
    }
    free(copy);
}

static int host_allowed_locked(const char *name) {
    if (!name || !*name)
        return 0;
    load_hosts_locked();
    for (size_t i = 0; i < allowed_host_count; i++) {
        if (strcasecmp(name, allowed_hosts[i]) == 0)
            return 1;
    }
    return 0;
}

static int host_allowed(const char *name) {
    pthread_mutex_lock(&guard);
    int result = host_allowed_locked(name);
    pthread_mutex_unlock(&guard);
    return result;
}

static int is_loopback(const struct sockaddr *address) {
    if (!address)
        return 0;
    if (address->sa_family == AF_UNIX)
        return 1;
    if (address->sa_family == AF_INET) {
        const struct sockaddr_in *in = (const struct sockaddr_in *)address;
        return (ntohl(in->sin_addr.s_addr) >> 24) == 127;
    }
    if (address->sa_family == AF_INET6) {
        const struct sockaddr_in6 *in6 = (const struct sockaddr_in6 *)address;
        return IN6_IS_ADDR_LOOPBACK(&in6->sin6_addr);
    }
    return 0;
}

static int is_local_name(const char *name) {
    struct in_addr v4;
    struct in6_addr v6;

    if (!name || !*name)
        return 1;
    if (strcmp(name, "localhost") == 0 || strcmp(name, "localhost.") == 0)
        return 1;
    if (strcmp(name, "0.0.0.0") == 0 || strcmp(name, "::") == 0)
        return 1;
    if (inet_pton(AF_INET, name, &v4) == 1 &&
        (ntohl(v4.s_addr) >> 24) == 127)
        return 1;
    if (inet_pton(AF_INET6, name, &v6) == 1 &&
        IN6_IS_ADDR_LOOPBACK(&v6))
        return 1;
    return 0;
}

static int addr_allowed_locked(const struct sockaddr *address) {
    if (!address)
        return 0;
    for (size_t i = 0; i < allowed_addr_count; i++) {
        const struct sockaddr *saved =
            (const struct sockaddr *)&allowed_addrs[i];
        if (saved->sa_family != address->sa_family)
            continue;
        if (address->sa_family == AF_INET) {
            const struct sockaddr_in *a = (const struct sockaddr_in *)address;
            const struct sockaddr_in *b = (const struct sockaddr_in *)saved;
            if (memcmp(&a->sin_addr, &b->sin_addr, sizeof(a->sin_addr)) == 0)
                return 1;
        } else if (address->sa_family == AF_INET6) {
            const struct sockaddr_in6 *a =
                (const struct sockaddr_in6 *)address;
            const struct sockaddr_in6 *b = (const struct sockaddr_in6 *)saved;
            if (memcmp(&a->sin6_addr, &b->sin6_addr,
                       sizeof(a->sin6_addr)) == 0)
                return 1;
        }
    }
    return 0;
}

static int addr_allowed(const struct sockaddr *address) {
    pthread_mutex_lock(&guard);
    int result = addr_allowed_locked(address);
    pthread_mutex_unlock(&guard);
    return result;
}

static void remember_locked(struct addrinfo *results) {
    for (struct addrinfo *item = results; item; item = item->ai_next) {
        if (item->ai_family != AF_INET && item->ai_family != AF_INET6)
            continue;
        if (item->ai_addrlen > sizeof(struct sockaddr_storage))
            continue;
        if (addr_allowed_locked(item->ai_addr))
            continue;
        if (allowed_addr_count >= MAX_ALLOWED_ADDRS)
            return;
        memcpy(&allowed_addrs[allowed_addr_count], item->ai_addr,
               item->ai_addrlen);
        allowed_addr_count++;
    }
}

static void describe(const struct sockaddr *address, char *buffer,
                     size_t size) {
    if (!address) {
        snprintf(buffer, size, "(null)");
        return;
    }
    if (address->sa_family == AF_INET) {
        const struct sockaddr_in *in = (const struct sockaddr_in *)address;
        char host[INET_ADDRSTRLEN];
        inet_ntop(AF_INET, &in->sin_addr, host, sizeof(host));
        snprintf(buffer, size, "%s:%u", host, ntohs(in->sin_port));
        return;
    }
    if (address->sa_family == AF_INET6) {
        const struct sockaddr_in6 *in6 = (const struct sockaddr_in6 *)address;
        char host[INET6_ADDRSTRLEN];
        inet_ntop(AF_INET6, &in6->sin6_addr, host, sizeof(host));
        snprintf(buffer, size, "[%s]:%u", host, ntohs(in6->sin6_port));
        return;
    }
    snprintf(buffer, size, "family=%d", address->sa_family);
}

__attribute__((constructor)) static void netlock_start(void) {
    pthread_mutex_lock(&guard);
    load_hosts_locked();
    pthread_mutex_unlock(&guard);
    note("active", NULL);
}

int connect(int socket, const struct sockaddr *address, socklen_t length) {
    static int (*real_connect)(int, const struct sockaddr *, socklen_t);

    if (!real_connect)
        real_connect = (int (*)(int, const struct sockaddr *, socklen_t))
            dlsym(RTLD_NEXT, "connect");

    if (address &&
        (address->sa_family == AF_INET || address->sa_family == AF_INET6) &&
        !is_loopback(address) && !addr_allowed(address)) {
        char detail[128];
        describe(address, detail, sizeof(detail));
        note("blocked connect", detail);
        errno = ENETUNREACH;
        return -1;
    }
    return real_connect(socket, address, length);
}

int getaddrinfo(const char *node, const char *service,
                const struct addrinfo *hints, struct addrinfo **result) {
    static int (*real_getaddrinfo)(const char *, const char *,
                                   const struct addrinfo *,
                                   struct addrinfo **);

    if (!real_getaddrinfo)
        real_getaddrinfo = (int (*)(const char *, const char *,
                                    const struct addrinfo *,
                                    struct addrinfo **))
            dlsym(RTLD_NEXT, "getaddrinfo");

    if (!is_local_name(node) && !host_allowed(node)) {
        note("blocked resolve", node);
        if (result)
            *result = NULL;
        return EAI_NONAME;
    }

    int status = real_getaddrinfo(node, service, hints, result);
    if (status == 0 && result && *result) {
        pthread_mutex_lock(&guard);
        remember_locked(*result);
        pthread_mutex_unlock(&guard);
    }
    return status;
}

ssize_t sendto(int socket, const void *buffer, size_t length, int flags,
               const struct sockaddr *address, socklen_t address_length) {
    static ssize_t (*real_sendto)(int, const void *, size_t, int,
                                  const struct sockaddr *, socklen_t);

    if (!real_sendto)
        real_sendto = (ssize_t (*)(int, const void *, size_t, int,
                                   const struct sockaddr *, socklen_t))
            dlsym(RTLD_NEXT, "sendto");

    if (address &&
        (address->sa_family == AF_INET || address->sa_family == AF_INET6) &&
        !is_loopback(address) && !addr_allowed(address)) {
        char detail[128];
        describe(address, detail, sizeof(detail));
        note("blocked datagram", detail);
        errno = ENETUNREACH;
        return -1;
    }
    return real_sendto(socket, buffer, length, flags, address, address_length);
}

ssize_t sendmsg(int socket, const struct msghdr *message, int flags) {
    static ssize_t (*real_sendmsg)(int, const struct msghdr *, int);

    if (!real_sendmsg)
        real_sendmsg = (ssize_t (*)(int, const struct msghdr *, int))
            dlsym(RTLD_NEXT, "sendmsg");

    if (message && message->msg_name &&
        message->msg_namelen >= sizeof(struct sockaddr) &&
        (((const struct sockaddr *)message->msg_name)->sa_family == AF_INET ||
         ((const struct sockaddr *)message->msg_name)->sa_family == AF_INET6) &&
        !is_loopback((const struct sockaddr *)message->msg_name) &&
        !addr_allowed((const struct sockaddr *)message->msg_name)) {
        char detail[128];
        describe((const struct sockaddr *)message->msg_name, detail,
                 sizeof(detail));
        note("blocked message", detail);
        errno = ENETUNREACH;
        return -1;
    }
    return real_sendmsg(socket, message, flags);
}
