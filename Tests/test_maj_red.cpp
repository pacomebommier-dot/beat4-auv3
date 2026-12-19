#include "../Beat4AU/Beat4Set.hpp"
#include <cassert>
int main() {
    using Gesture = beat4::XoneSetGesture;
    using Action = Gesture::Action;
    Gesture g;
    assert(g.event(31, true, 0)==Action::None);
    assert(g.event(12, true, 0.1)==Action::None);
    assert(g.event(12, true, 0.2)==Action::None);
    assert(g.event(31, false, 0.3)==Action::None);
    assert(g.event(12, false, 1)==Action::ToggleSet);
    assert(g.event(12, false, 1.1)==Action::None);
    assert(g.event(12, true, 2)==Action::None);
    assert(g.event(12, false, 2.1)==Action::Short);
    assert(g.event(12, true, 3)==Action::None);
    assert(g.event(12, false, 4)==Action::Long);
    beat4::SetEngine s;
    s.slots[2]=6;
    s.cursor=0;
    s.activePosition=2;
    s.queuedPosition=4;
    s.program.active=6;
    s.program.selected=8;
    s.toggleFromXone();
    assert(s.on && s.cursor==2 && s.activePosition==2 && s.queuedPosition==4);
    assert(s.program.active==6 && s.program.selected==8);
    s.toggleFromXone();
    assert(!s.on && s.program.selected==8);
    assert(beat4::redLedNote(false,false)==-1 && beat4::redLedNote(false,true)==-1);
    assert(beat4::redLedNote(true,false)==16 && beat4::redLedNote(true,true)==12);
    assert(beat4::xoneRampPress(0x9E,26,127));
    assert(!beat4::xoneRampPress(0x8E,26,0));
    assert(!beat4::xoneRampPress(0x9E,26,0));
    assert(!beat4::xoneRampPress(0x9E,27,127));
    assert(!beat4::xoneRampPress(0x90,26,127));
    assert(beat4::xoneRampActivation(7,0,0)==0);
    assert(beat4::xoneRampActivation(7,64,0)==((8<<6)|11));
    assert(beat4::xoneRampActivation(7,9,0)==((8<<6)|8));
    for(int bars=0;bars<=20;++bars){
        const int saved=((bars+1)<<1)|1;
        const int off=beat4::xoneRampActivation(0,saved,0);
        assert(off==(64|(saved-1)));
        assert(beat4::xoneRampActivation(0,saved,off)==(64|saved));
    }
    const int enabled=beat4::xoneRampActivation(7,10,0);
    assert(enabled==((8<<6)|11));
    assert(beat4::xoneRampActivation(7,10,enabled)==((8<<6)|10));
    assert(beat4::xoneRampActivation(7,12,0)==((8<<6)|13));
    assert(beat4::xoneRampActivation(7,10,(8<<6)|4)==((8<<6)|5));
    assert(beat4::xoneRampActivation(7,10,(9<<6)|5)==enabled);
}
