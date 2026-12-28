#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>

static uint16_t checksum(const uint8_t *p, size_t n) {
    uint32_t sum = 0;
    for (; n >= 2; n -= 2, p += 2) sum += (p[0] << 8) | p[1];
    if (n) sum += p[0] << 8;
    while (sum >> 16) sum = (sum >> 16) + (sum & 65535);
    return (uint16_t)~sum;
}

static int ipHeader(const uint8_t *p, size_t n) {
    if (n < 20 || p[0] >> 4 != 4 || p[9] != 1) return 0;
    int len = (p[0] & 15) * 4;
    return len >= 20 && n >= (size_t)len + 8 ? len : 0;
}

// Match both direct replies and the original echo header quoted inside ICMP errors.
static int classify(const uint8_t *p, size_t n, const uint8_t *request,
                    const void *dest, int fromTarget) {
    if (n < 8) return 0;
    if (p[0] >> 4 == 4) {
        int len = ipHeader(p,n);
        if (!len) return 0;
        p += len;
        n -= len;
    }
    if (p[0] == 0 && !p[1] && fromTarget && !memcmp(p+4,request+4,4)) return 2;
    if (p[0] != 3 && !(p[0] == 11 && !p[1])) return 0;
    int inner = ipHeader(p+8,n-8);
    if (!inner || memcmp(p+8+16,dest,4) || memcmp(p+8+inner,request,8)) return 0;
    return p[0] == 11 ? 1 : 3;
}

// RFC 5389 IPv4 binding success. Require a matching transaction ID and
// structurally complete attributes. Prefer XOR-MAPPED-ADDRESS over MAPPED-ADDRESS.
static int stunAddress(const uint8_t *p, size_t n, const uint8_t *request,
                       uint8_t *out, uint16_t *port) {
    if (n < 20 || p[0] != 1 || p[1] != 1 || memcmp(p+4,request+4,16)) return 0;
    size_t end = 20u + (p[2] << 8) + p[3];
    if (end != n || (end & 3)) return 0;
    const uint8_t *found = NULL;
    for (size_t i=20; i+4<=end;) {
        size_t len = (p[i+2] << 8) + p[i+3];
        if (i+4+len > end) return 0;
        if (p[i] == 0 && len == 8 && p[i+5] == 1 &&
            (p[i+1] == 32 || (!found && p[i+1] == 1))) found = p+i;
        i += 4 + ((len+3) & ~(size_t)3);
    }
    if (!found) return 0;
    int encoded = found[1] == 32;
    *port = ((found[6] << 8) | found[7]) ^ (encoded ? 0x2112 : 0);
    for (int j=0;j<4;j++) out[j] = found[8+j] ^ (encoded ? request[4+j] : 0);
    return *port != 0;
}

// Extract the alternate IPv4 endpoint only from an already validated Binding
// success. Never follow a returned address into a local or reserved network.
static int alternate4(const uint8_t *data, size_t n, uint8_t *ip, uint16_t *port) {
    for (size_t i=20; i+4<=n; ) {
        size_t length = data[i+2]*256u + data[i+3];
        if (length > n-i-4) return 0;
        if (data[i]==0x80 && data[i+1]==0x2c && length==8 && data[i+5]==1) {
            const uint8_t *a=data+i+8;
            if (!a[0] || a[0]==10 || a[0]==127 || a[0]>=224 ||
                (a[0]==100 && a[1]>=64 && a[1]<=127) ||
                (a[0]==169 && a[1]==254) || (a[0]==172 && a[1]>=16 && a[1]<=31) ||
                (a[0]==192 && (a[1]==0 || a[1]==168 || (a[1]==88 && a[2]==99))) ||
                (a[0]==198 && (a[1]==18 || a[1]==19 || (a[1]==51 && a[2]==100))) ||
                (a[0]==203 && a[1]==0 && a[2]==113)) return 0;
            *port=(uint16_t)(data[i+6]*256u+data[i+7]);
            if (*port<1024) return 0;
            memcpy(ip,a,4);
            return 1;
        }
        i += 4 + ((length+3) & ~(size_t)3);
    }
    return 0;
}

static size_t changeRequest(uint8_t *data, uint8_t change) {
    data[3]=change ? 8 : 0;
    if (!change) return 20;
    uint8_t attr[8]={0,3,0,4,0,0,0,change};
    memcpy(data+20,attr,8);
    return 28;
}
