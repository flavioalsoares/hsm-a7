/* host/pilha/test_redecfg.c -- a configuracao de rede no PC (fase 9, D5)
 *
 * Compila fw/src/redecfg.c com uma flash de mentira (8 KB, so desce bits,
 * como a de verdade) e confere as regras de redecfg_valida() e as duas
 * copias: a gravacao vai para a que nao esta em uso, uma copia corrompida
 * faz valer a anterior, e sem copia valida vale a de fabrica.
 * Quem roda e host/test_pilha.py.
 */
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include "redecfg.h"
static uint8_t mem[0x2000]; static int presente=1;
int flash_presente(void){return presente;}
int flash_le(uint32_t a, uint8_t *b, uint32_t n){memcpy(b,&mem[a-0x402000],n);return 0;}
int flash_apaga_4k(uint32_t a){memset(&mem[a-0x402000],0xFF,4096);return 0;}
int flash_grava(uint32_t a,const uint8_t*b,uint32_t n){for(uint32_t i=0;i<n;i++)mem[a-0x402000+i]&=b[i];return 0;}
uint32_t crc32_hsm(const uint8_t *d, uint32_t n){uint32_t c=0xFFFFFFFF;for(uint32_t i=0;i<n;i++){c^=d[i];for(int k=0;k<8;k++)c=(c&1)?(c>>1)^0xEDB88320:c>>1;}return ~c;}
static int v(int a,int b,int c,int d,uint32_t m,uint32_t g,int p){uint8_t x[14]={a,b,c,d,m>>24,m>>16,m>>8,m,g>>24,g>>16,g>>8,g,p>>8,p};return redecfg_valida(x);}
int main(void){
 int f=0;
#define E(cond) if(!(cond)){printf("FALHA linha %d\n",__LINE__);f++;}
 E(v(10,10,10,10,0xFFFFFF00,0,1500)==0)
 E(v(10,10,10,20,0xFFFFFF00,0x0A0A0A01,1600)==0)
 E(v(192,168,1,2,0xFFFFFFFC,0,1)==0)      /* /30 */
 E(v(10,0,0,1,0x80000000,0,1)==0)         /* /1  */
 E(v(10,10,10,10,0xFFFFFFFE,0,1500)!=0)   /* /31 */
 E(v(10,10,10,10,0xFFFFFFFF,0,1500)!=0)
 E(v(10,10,10,10,0,0,1500)!=0)
 E(v(10,10,10,10,0xFF00FF00,0,1500)!=0)
 E(v(10,10,10,0,0xFFFFFF00,0,1500)!=0)
 E(v(10,10,10,255,0xFFFFFF00,0,1500)!=0)
 E(v(0,1,2,3,0xFF000000,0,1500)!=0)
 E(v(127,0,0,1,0xFF000000,0,1500)!=0)
 E(v(224,0,0,1,0xFFFFFF00,0,1500)!=0)
 E(v(250,0,0,1,0xFFFFFF00,0,1500)!=0)
 E(v(10,10,10,10,0xFFFFFF00,0x0A0A0B01,1500)!=0)
 E(v(10,10,10,10,0xFFFFFF00,0x0A0A0A0A,1500)!=0)
 E(v(10,10,10,10,0xFFFFFF00,0x0A0A0AFF,1500)!=0)
 E(v(10,10,10,10,0xFFFFFF00,0,0)!=0)
 rede_cfg_t c; uint8_t g[14];
 memset(mem,0xFF,sizeof mem);
 E(redecfg_carrega(&c)==0 && c.ip[3]==10 && c.porta==1500)
 uint8_t n1[14]={10,10,10,20,255,255,255,0,10,10,10,1,0x06,0x40};
 E(redecfg_salva(n1)==0) redecfg_gravada(g); E(memcmp(g,n1,14)==0)
 E(redecfg_carrega(&c)==1 && c.ip[3]==20 && c.porta==1600)
 uint8_t n2[14]={10,10,10,30,255,255,255,0,0,0,0,0,0x05,0xDC};
 E(redecfg_salva(n2)==0) E(redecfg_carrega(&c)==1 && c.ip[3]==30)
 /* corrompe a copia mais nova: volta para a anterior */
 int novo = (mem[0x1004+3] > mem[0x0004+3]) ? 0x1000 : 0;
 mem[novo+10]^=1; E(redecfg_carrega(&c)==1 && c.ip[3]==20)
 /* a proxima gravacao vai para a copia corrompida, nao para a boa */
 E(redecfg_salva(n2)==0) E(redecfg_carrega(&c)==1 && c.ip[3]==30)
 mem[0x10]^=1; mem[0x1010]^=1; E(redecfg_carrega(&c)==0 && c.ip[3]==10)
 printf("%s\n", f?"FALHOU":"redecfg ok"); return f;}
