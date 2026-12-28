#include "Probe.h"
#include "Packet.h"
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>

static double nowMS(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return 1000.0*t.tv_sec + t.tv_nsec/1e6;
}

int resolve4(const char *host, char *ip) {
    struct addrinfo hints = {0}, *list = NULL;
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    if (getaddrinfo(host, NULL, &hints, &list)) return -1;
    struct sockaddr_in *a = (struct sockaddr_in *)list->ai_addr;
    int ok = inet_ntop(AF_INET, &a->sin_addr, ip, INET_ADDRSTRLEN) != NULL;
    freeaddrinfo(list);
    return ok ? 0 : -1;
}

int trace4(const char *ip, int ttl, uint16_t identifier, char *source, double *ms) {
    struct sockaddr_in dest = {0};
#ifdef __APPLE__
    dest.sin_len = sizeof(dest);
#endif
    dest.sin_family = AF_INET;
    if (inet_pton(AF_INET,ip,&dest.sin_addr) != 1) return -1;
    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP);
    if (fd < 0) return -1;
    int result = -1;
    if (setsockopt(fd,IPPROTO_IP,IP_TTL,&ttl,sizeof(ttl))) goto done;
    uint8_t req[16] = {8,0,0,0,identifier >> 8,identifier & 255,0,(uint8_t)ttl};
    uint16_t sum = checksum(req,sizeof(req));
    req[2] = sum >> 8;
    req[3] = sum & 255;
    double start = nowMS();
    if (sendto(fd,req,sizeof(req),0,(struct sockaddr *)&dest,sizeof(dest)) < 0) goto done;
    struct pollfd event = {fd,POLLIN,0};
    while (1) {
        int left = (int)(1500 - (nowMS()-start));
        if (left <= 0) { result = 0; break; }
        int ready = poll(&event,1,left);
        if (ready == 0) { result = 0; break; }
        if (ready < 0 && errno == EINTR) continue;
        if (ready < 0 || !(event.revents & POLLIN)) break;
        uint8_t data[2048];
        struct sockaddr_in from = {0};
        socklen_t size = sizeof(from);
        ssize_t n = recvfrom(fd,data,sizeof(data),MSG_DONTWAIT,(struct sockaddr *)&from,&size);
        if (n < 0) {
            if (errno == EAGAIN || errno == EINTR) continue;
            break;
        }
        int kind = classify(data,n,req,&dest.sin_addr,from.sin_addr.s_addr == dest.sin_addr.s_addr);
        if (!kind) continue;
        *ms = nowMS()-start;
        if (inet_ntop(AF_INET,&from.sin_addr,source,INET_ADDRSTRLEN)) result = kind;
        break;
    }
done:
    close(fd);
    return result;
}

#include <stdlib.h>
#include <ifaddrs.h>
#include <net/if.h>

static struct sockaddr_in endpoint4(uint16_t port) {
    struct sockaddr_in addr = {0};
    addr.sin_len = sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    return addr;
}

// UDP connect selects a source address without transmitting a probe.
static int localSource4(const struct sockaddr_in *target, struct in_addr *source) {
    int fd = socket(AF_INET,SOCK_DGRAM,0);
    if (fd < 0) return 0;
    struct sockaddr_in addr = {0};
    socklen_t size = sizeof(addr);
    int ok = !connect(fd,(const struct sockaddr *)target,sizeof(*target)) &&
             !getsockname(fd,(struct sockaddr *)&addr,&size) &&
             addr.sin_addr.s_addr != INADDR_ANY;
    close(fd);
    if (ok) *source = addr.sin_addr;
    return ok;
}

int routeInterface4(const char *ip, char *name) {
    struct sockaddr_in dest = endpoint4(443);
    struct in_addr src;
    if (inet_pton(AF_INET,ip,&dest.sin_addr)!=1 || !localSource4(&dest,&src)) return 0;
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list)) return 0;
    int ok = 0;
    for (const struct ifaddrs *a=list;a;a=a->ifa_next) {
        if (!a->ifa_addr || a->ifa_addr->sa_family != AF_INET || !(a->ifa_flags & IFF_UP)) continue;
        if (((struct sockaddr_in *)a->ifa_addr)->sin_addr.s_addr != src.s_addr) continue;
        if (strlen(a->ifa_name) >= 16 || (ok && strcmp(name,a->ifa_name))) { ok=0; break; }
        memcpy(name,a->ifa_name,strlen(a->ifa_name)+1);
        ok = 1;
    }
    freeifaddrs(list);
    return ok;
}

int natSocket4(uint16_t *localPort) {
    struct sockaddr_in addr = endpoint4(0);
    int fd = socket(AF_INET,SOCK_DGRAM,0);
    if (fd < 0) return -1;
    socklen_t size = sizeof(addr);
    if (bind(fd,(struct sockaddr *)&addr,sizeof(addr)) ||
        getsockname(fd,(struct sockaddr *)&addr,&size)) {
        close(fd);
        return -1;
    }
    *localPort = ntohs(addr.sin_port);
    return fd;
}

void natClose4(int fd) { if (fd >= 0) close(fd); }

// 1 valid reply, 0 timeout, -1 unsupported, changed path or transport error.
// Filtering must be measured BEFORE sending any packets to the alternate.
int natStep4(int fd, const char *ip, uint16_t port, int phase, Discovery4 *state) {
    struct sockaddr_in dest = endpoint4(port);
    if (inet_pton(AF_INET,ip,&dest.sin_addr)!=1 || phase<0 || phase>5) return -1;
    uint8_t flags=0;
    if (phase==1 || phase==2 || phase==4 || phase==5) {
        if (!state->otherIP || state->otherIP==dest.sin_addr.s_addr ||
            !state->otherPort || state->otherPort==port) return -1;
        if (phase==1) flags=6;
        if (phase==2) flags=2;
        if (phase>=4) dest.sin_addr.s_addr=state->otherIP;
        if (phase==5) dest.sin_port=htons(state->otherPort);
    }
    struct sockaddr_in expected=dest;
    if (flags & 4) expected.sin_addr.s_addr=state->otherIP;
    if (flags & 2) expected.sin_port=htons(state->otherPort);
    struct in_addr local;
    if (!localSource4(&dest,&local)) return -1;
    if (phase!=0 && local.s_addr!=state->sourceIP) return -1;
    state->sourceIP=local.s_addr;
    uint8_t req[28]={0,1,0,0,33,18,164,66}, response[1500], out[4];
    arc4random_buf(req+8,12);
    size_t size=changeRequest(req,flags);
    for (int attempt=0;attempt<2;attempt++) {
        if (sendto(fd,req,size,0,(struct sockaddr *)&dest,sizeof(dest))!=(ssize_t)size) return -1;
        double limit = nowMS() + (attempt == 0 ? 700 : 1400);
        struct pollfd event={fd,POLLIN,0};
        for (;;) {
            int left = (int)(limit-nowMS());
            if (left<=0) break;
            int ready=poll(&event,1,left);
            if (ready==0) break;
            if (ready<0 || !(event.revents&POLLIN)) return -1;
            struct sockaddr_in peer = {0};
            socklen_t length = sizeof(peer);
            ssize_t n = recvfrom(fd,response,sizeof(response),MSG_DONTWAIT,(struct sockaddr *)&peer,&length);
            if (n<0) return -1;
            if (n<20 || memcmp(response+4,req+4,16)) continue;
            if (peer.sin_addr.s_addr!=expected.sin_addr.s_addr || peer.sin_port!=expected.sin_port) return -1;
            if (!stunAddress(response,(size_t)n,req,out,&state->mappedPort)) return -1;
            memcpy(&state->mappedIP,out,4);
            if (phase==0) {
                state->otherIP=0;
                state->otherPort=0;
                alternate4(response,(size_t)n,(uint8_t *)&state->otherIP,&state->otherPort);
            }
            return 1;
        }
    }
    return 0;
}

int natSample4(int fd, const char *ip, uint16_t port, char *local, char *mapped) {
    Discovery4 result={0};
    if (natStep4(fd,ip,port,0,&result)!=1) return 0;
    if (!inet_ntop(AF_INET,&result.sourceIP,local,INET_ADDRSTRLEN) ||
        !inet_ntop(AF_INET,&result.mappedIP,mapped,INET_ADDRSTRLEN)) return 0;
    return result.mappedPort;
}

int systemAnswers4(const char *host, char *out, int capacity) {
    struct addrinfo hints={0}, *list=NULL;
    hints.ai_family=AF_INET;
    hints.ai_socktype=SOCK_STREAM;
    if (capacity<1 || getaddrinfo(host,NULL,&hints,&list)) return -1;
    int used=0;
    out[0]=0;
    for (struct addrinfo *a=list;a;a=a->ai_next) {
        char buf[INET_ADDRSTRLEN];
        if (!inet_ntop(AF_INET,&((struct sockaddr_in *)a->ai_addr)->sin_addr,buf,sizeof(buf))) continue;
        int len=(int)strlen(buf);
        if (used+len+2>capacity) break;
        if (used) out[used++]=',';
        memcpy(out+used,buf,(size_t)len+1);
        used+=len;
    }
    freeaddrinfo(list);
    return used;
}

int stun4(char *source) {
    char ip[INET_ADDRSTRLEN], local[INET_ADDRSTRLEN];
    if (resolve4("stun.cloudflare.com",ip)) return 0;
    uint16_t port;
    int fd = natSocket4(&port);
    if (fd < 0) return 0;
    int ok = natSample4(fd,ip,3478,local,source) > 0;
    natClose4(fd);
    return ok;
}
