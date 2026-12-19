#include "MiniPolicy.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(RKDecide(true,true,false,true,false)==RKLeave);
    assert(RKDecide(true,false,true,true,true)==RKRestore);
    assert(RKDecide(true,false,true,false,false)==RKRestore);
    assert(RKDecide(true,false,true,true,false)==RKReload);
    assert(RKDecide(true,true,true,true,false)==RKStay);
    assert(RKDecide(true,false,false,true,false)==RKStay);
    assert(RKDecide(false,false,true,true,false)==RKStay);
    assert(RKMayResume(true,34.2,1));
    assert(!RKMayResume(false,34.2,1));
    assert(!RKMayResume(true,NAN,1));
    assert(!RKMayResume(true,4,9));
    assert(RKTime(NAN,15)==15 && RKTime(-1,15)==15 && RKTime(0,15)==0);
    assert(RKCanFloat(true,false,true,true,1));
    for(int i=0;i<5;i++) assert(!RKCanFloat(i!=0,i==1,i!=2,i!=3,i==4?7:1));
    puts("PASS mini routing, playback and resume guards");
}
