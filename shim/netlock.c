/*
 * netlock.c - local-only network guard for OpenCode on Termux.
 *
 * Loaded with LD_PRELOAD alongside execshim.so. It allows loopback and Unix
 * sockets and refuses non-loopback TCP connects, UDP sends, and hostname
 * resolution. This keeps the OpenCode process from reaching remote services
 * unless the launcher is started with OT_ALLOW_REMOTE=1.
 *
 * This is a process-level guard. Bionic child tools and the operating system
 * are outside its scope; use an OS firewall for a system-wide guarantee.
 *
 * SPDX-License-Identifier: MIT
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dlfcn.h>
#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>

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

__attribute__((constructor)) static void netlock_start(void) {
    note("active", NULL);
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

static void describe(const struct sockaddr *address, char *buffer, size_t size) {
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

int connect(int socket, const struct sockaddr *address, socklen_t length) {
    static int (*real_connect)(int, const struct sockaddr *, socklen_t);

    if (!real_connect)
        real_connect = (int (*)(int, const struct sockaddr *, socklen_t))
            dlsym(RTLD_NEXT, "connect");

    if (address &&
        (address->sa_family == AF_INET || address->sa_family == AF_INET6) &&
        !is_loopback(address)) {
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

    if (!is_local_name(node)) {
        note("blocked resolve", node);
        if (result)
            *result = NULL;
        return EAI_NONAME;
    }
    return real_getaddrinfo(node, service, hints, result);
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
        !is_loopback(address)) {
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
        (message->msg_namelen >= sizeof(struct sockaddr)) &&
        (((const struct sockaddr *)message->msg_name)->sa_family == AF_INET ||
         ((const struct sockaddr *)message->msg_name)->sa_family == AF_INET6) &&
        !is_loopback((const struct sockaddr *)message->msg_name)) {
        char detail[128];
        describe((const struct sockaddr *)message->msg_name, detail,
                 sizeof(detail));
        note("blocked message", detail);
        errno = ENETUNREACH;
        return -1;
    }
    return real_sendmsg(socket, message, flags);
}
