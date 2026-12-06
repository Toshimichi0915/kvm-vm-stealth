/* CPUID probe compiled in the guest with MSVC (cl /O2 cpuid-probe.c).
 * Checks: hypervisor leaves 0x40000000.. are stripped, leaf 7.EDX bits 26/27/31 clear
 * on AMD (VM detector "CPUID_SIGNATURE"), leaf 0 vendor/max. */
#include <stdio.h>
#include <intrin.h>
static void pr(int leaf,int sub){int r[4];__cpuidex(r,leaf,sub);printf("leaf %08X.%d: %08X %08X %08X %08X\n",leaf,sub,r[0],r[1],r[2],r[3]);}
int main(void){
  pr(0,0); pr(1,0); pr(7,0);
  pr(0x04201337,0);            /* invalid leaf: must equal leaf 0x40000000 (both zero) */
  pr(0x40000000,0); pr(0x40000001,0); pr(0x40000100,0);
  pr(0x80000000,0); pr(0x80000001,0); pr(0x80000007,0); pr(0x80000008,0); pr(0x8000001e,0);
  { int r[4]; __cpuidex(r,7,0); printf("leaf7.EDX intel-only bits 26/27/31 = %d %d %d (want 0 0 0)\n",(r[3]>>26)&1,(r[3]>>27)&1,(r[3]>>31)&1); }
  return 0;
}
