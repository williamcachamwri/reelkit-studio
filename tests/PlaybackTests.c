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
    assert(!rsShouldCaptureThumb(false,false,NAN,0.4,false,10,NAN));
    assert(rsShouldCaptureThumb(false,false,NAN,1.5,false,10,NAN));
    assert(!rsShouldCaptureThumb(false,false,NAN,2.0,false,12,10));
    assert(rsShouldCaptureThumb(false,false,NAN,2.0,false,14.1,10));
    assert(!rsShouldCaptureThumb(true,false,2.0,5.0,false,20,10));
    assert(rsShouldCaptureThumb(true,true,0.0,3.0,true,20,10));
    assert(!rsShouldCaptureThumb(true,false,4.0,4.5,true,20,10));
    assert(rsShouldCaptureThumb(true,false,4.0,5.0,true,20,10));
    assert(!rsShouldCaptureThumb(false,false,NAN,NAN,true,20,10));
    puts("PASS speed, ID/position checks, loop detection, scroll bounds and thumb throttling");
}
