#include "../Pulse/Packet.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    uint8_t request[8]={8,0,0,0,12,34,0,6};
    uint16_t sum=checksum(request,8);
    request[2]=sum>>8;
    request[3]=sum&255;
    assert(checksum(request,8)==0);
    uint8_t dst[]={1,2,3,4};
    uint8_t p[56]={0x45};
    p[9]=1; p[20]=11; p[28]=0x45; p[37]=1;
    memcpy(p+44,dst,4); memcpy(p+48,request,8);
    for(size_t i=0;i<56;i++) assert(!classify(p,i,request,dst,0));
    assert(classify(p,56,request,dst,0)==1);
    p[20]=3;
    assert(classify(p+20,36,request,dst,0)==3);
    p[55]++;
    assert(!classify(p,56,request,dst,0));
    p[20]=0;
    memcpy(p+24,request+4,4);
    assert(classify(p,28,request,dst,1)==2);
    assert(!classify(p,28,request,dst,0));
    uint8_t req[20]={0,1,0,0,33,18,164,66};
    uint8_t reply[32]={1,1,0,12,33,18,164,66}, mapped[4];
    uint16_t port=0;
    reply[26]=0x12 ^ 0x21; reply[27]=0x34 ^ 0x12;
    reply[21]=32; reply[23]=8; reply[25]=1;
    for (int i=0;i<4;i++) reply[28+i]=req[4+i]^dst[i];
    for (int i=0;i<32;i++) assert(!stunAddress(reply,i,req,mapped,&port));
    assert(stunAddress(reply,32,req,mapped,&port) && !memcmp(mapped,dst,4));
    assert(port==0x1234);
    reply[23]=9;
    assert(!stunAddress(reply,32,req,mapped,&port));
    reply[23]=8;
    reply[21]=1;
    memcpy(reply+28,dst,4);
    reply[26]=1; reply[27]=2;
    assert(stunAddress(reply,32,req,mapped,&port) && port==258 && !memcmp(mapped,dst,4));
    reply[26]=0; reply[27]=0;
    assert(!stunAddress(reply,32,req,mapped,&port));
    reply[27]=2;
    reply[10]=1;
    assert(!stunAddress(reply,32,req,mapped,&port));
    uint8_t extended[44]={0}, request2[28]={0};
    extended[20]=0x80; extended[21]=0x2c; extended[23]=8; extended[25]=1;
    extended[26]=0x0d; extended[27]=0x97;
    memcpy(extended+28,dst,4);
    assert(alternate4(extended,32,mapped,&port) && port==3479 && !memcmp(dst,mapped,4));
    assert(!alternate4(extended,31,mapped,&port));
    extended[28]=10;
    assert(!alternate4(extended,32,mapped,&port));
    assert(changeRequest(request2,0)==20 && request2[3]==0);
    assert(changeRequest(request2,6)==28 && request2[3]==8 && request2[21]==3 && request2[27]==6);
    assert(changeRequest(request2,2)==28 && request2[27]==2);
    puts("Packet tests passed");
}
