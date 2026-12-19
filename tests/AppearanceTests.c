#include "AppearanceRules.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    assert(RSCharcoal(24/255.,25/255.,26/255.,1));
    assert(RSCharcoal(36/255.,37/255.,38/255.,1));
    assert(RSCharcoal(28/255.,28/255.,29/255.,1));
    assert(!RSCharcoal(.1,.1,.1,.7));
    assert(!RSCharcoal(.08,.08,.17,1));
    assert(!RSCharcoal(0,0,0,1));
    assert(!RSCharcoal(.92,.92,.92,1));
    assert(!RSCharcoal(NAN,.1,.1,1));
    assert(RSClearDecision(true,false,false)==RSClearApply);
    assert(RSClearDecision(true,false,true)==RSClearUnchanged);
    assert(RSClearDecision(true,true,false)==RSClearUnchanged);
    assert(RSClearDecision(false,true,false)==RSClearUnchanged);
    assert(RSClearDecision(false,true,true)==RSClearUndo);
    assert(RSClearDecision(false,false,true)==RSClearUnchanged);
    puts("PASS OLED shade filter, Clean Reels ownership and rollback");
}
