#include "../DUCK/DuckAU/YellowLayer.hpp"
#include <cassert>
int main(){
 beat4::YellowLayer d;assert(!d.enabled());
 d.receive(0xe9,89,32);assert(d.enabled());
 d.receive(0x9e,15,127);assert(!d.enabled()&&!d.on);
 d.receive(0xe9,89,96);assert(d.on);
 for(int i=0;i<1000;++i)d.receive(0xe9,89,96);
 d.receive(0x9e,15,127);d.receive(0x8e,15,0);assert(d.on);
 d.receive(0xe9,88,32);d.receive(0xe8,89,32);d.receive(0xe9,89,31);assert(d.on);
 d={};d.receive(0xe9,89,96);assert(d.on&&!d.enabled());
 d.receive(0xe9,89,32);assert(d.enabled());
}
