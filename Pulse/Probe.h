#pragma once
#include <stdint.h>
int resolve4(const char *host, char *ip);
int trace4(const char *ip, int ttl, uint16_t identifier, char *source, double *ms);

int stun4(char *source);

// Output buffers must hold at least 16 bytes.
int routeInterface4(const char *ip, char *name);
int natSocket4(uint16_t *localPort);
int natSample4(int fd, const char *ip, uint16_t port, char *local, char *mapped);
void natClose4(int fd);

typedef struct {
    uint32_t otherIP;
    uint16_t otherPort;
    uint32_t mappedIP;
    uint16_t mappedPort;
    uint32_t sourceIP;
} Discovery4;
int natStep4(int fd, const char *ip, uint16_t port, int phase, Discovery4 *state);
int systemAnswers4(const char *host, char *out, int capacity);
