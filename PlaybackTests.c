#include <assert.h>
#include <stdio.h>
#include "PlaybackRules.h"
int main(void){
    assert(rsSpeed(0)==1 && rsSpeed(3)==3 && rsSpeed(.5)==.5 && rsSpeed(NAN)==1 && rsSpeed(4)==1);
    assert(rsSeekable(true,7,12) && !rsSeekable(false,7,12) && !rsSeekable(true,4.9,5) && !rsSeekable(true,NAN,10));
    assert(rsLooped(14.6,.2,15,.35) && !rsLooped(1,.2,15,.35) && !rsLooped(14.6,.2,15,2));
    double y=0;
    assert(rsNextPage(-10,760,1200,&y) && y==750);
    assert(!rsNextPage(750,760,1200,&y));
    assert(!rsNextPage(750,NAN,1200,&y));
    puts("PASS speed, ID/position checks, loop detection and scroll bounds");
}
