#pragma once
#include "Beat4Layout.hpp"
namespace beat4 {
struct RelayRows {
 double font,top;
 bool wrapRelay,wrapSong;
};
inline RelayRows relayRowsFor(double W,double H,double preferredTop) noexcept {
 const double available=W*.91;
 const double font=std::min(std::clamp(W*.0125,12.,18.),available/23.65);
 const double core=23.65*font,extra=15.55*font,gap=1.85*font;
 const bool wrapRelay=core+gap+extra>available;
 const bool wrapSong=(wrapRelay?extra:core+gap+extra)+(1.15+20.95)*font>available;
 const double height=(1.7+(int(wrapRelay)+int(wrapSong))*2.5)*font;
 return {font,std::min(preferredTop,H-8-height),wrapRelay,wrapSong};
}
inline Layout relayLayoutFor(double W,double H) noexcept {
 auto l=layoutFor(W,H);const double m=W*.045;
 auto text=[](double x,double baseline,double w,double f){return Rect{x,baseline-f,w,f*1.25};};
 l.bpmSize=l.portrait?std::min(W*.108,H*.075):std::min(W*.04,H*.085);
 l.songSize=l.portrait?std::min(W*.087,H*.06):std::min(W*.046,H*.09);
 if(!l.portrait){l.bpm=text(m,H*.877,W*.27,l.bpmSize);l.song=text(W*.365,H*.883,W-m-W*.365,l.songSize);l.toggle={W*.318,l.song.y+(l.song.h-32*l.scale)/2,std::max(24.,std::min(40.,W*.035)),32*l.scale};}
 else{l.bpm.h=l.bpmSize*1.25;l.song.h=l.songSize*1.25;}
 const double font=std::clamp(W*.014,12.,22.),setWidth=std::ceil(7*.62*font+12),edit=28,right=W-m;
 const double y=l.song.y+(l.song.h-28)/2;
 l.setToggle={right-setWidth-edit-8,y,setWidth,28};l.setEditor={right-edit,y,edit,28};l.song.w=std::max(0.,l.setToggle.x-12-l.song.x);
 const auto rows=relayRowsFor(W,H,l.modeControl.y);
 const double lowerBottom=std::max({l.bpm.y+l.bpm.h,l.song.y+l.song.h,l.toggle.y+l.toggle.h,l.setEditor.y+l.setEditor.h});
 const double lowerShift=std::max(0.,lowerBottom+4-rows.top);
 for(Rect* rect:{&l.bpm,&l.song,&l.toggle,&l.setToggle,&l.setEditor})rect->y-=lowerShift;
 const double liveSize=std::clamp(l.modeSize,10.,18.);
 const double liveHeight=1.25*liveSize+std::clamp(liveSize*.7,6.,12.)+3;
 const double kickBottom=std::max(l.kick.y+l.kick.h,l.levelSlider.y+l.levelSlider.h);
 const double kickShift=lowerShift>0?std::max(0.,kickBottom+4-std::min(l.song.y,l.bpm.y-liveHeight)):0.;
 for(Rect* rect:{&l.kick,&l.levelLabel,&l.levelSlider})rect->y-=kickShift;
 if(kickShift>0)l.bars.h=std::max(0.,std::min(l.bars.h,std::min(l.kick.y,l.levelSlider.y)-4-l.bars.y));
 return l;
}
struct RelayControls {Rect queue,steps,ramp,bars,save,presetA,presetB,relay,loop,fadeLabel,fade,sub,subValue,rack,rackValue,floor,floorValue;double font=12;};
inline RelayControls relayControlsFor(double W,double H) noexcept {
 const auto l=layoutFor(W,H);RelayControls r;const double m=W*.045;
 const auto rows=relayRowsFor(W,H,l.modeControl.y);
 const double f=rows.font,row=1.7*f,rowPitch=row+.8*f,gap=1.85*f;
 const bool wrap=rows.wrapRelay,wrapSong=rows.wrapSong;
 r.font=f;double y=rows.top;
 double x=m;r.queue={x,y,3.65*f,row};x+=4.3*f;r.steps={x,y,5*f,row};x+=6.3*f;
 r.ramp={x,y,3.85*f,row};x+=3.85*f;r.bars={x,y+.1*f,2.7*f,1.5*f};x+=3.55*f;r.save={x,y,2.8*f,row};
 x+=3.4*f;r.presetA={x,y,f,row};x+=1.25*f;r.presetB={x,y,f,row};
 x=wrap?m:x+f+gap;if(wrap)y+=row+.8*f;
 r.relay={x,y,3.7*f,row};x+=4.55*f;r.loop={x,y+.1*f,2.7*f,1.5*f};x+=3.55*f;
 r.fadeLabel={x,y,3.7*f,row};x+=4.55*f;r.fade={x,y+.1*f,2.7*f,1.5*f};
 x=wrapSong?m:x+2.7*f+1.15*f;if(wrapSong)y+=rowPitch;
 r.sub={x,y,2*f,row};x+=2.25*f;
 r.subValue={x,y+.1*f,5.1*f,1.5*f};x+=5.75*f;
 r.rack={x,y,2.8*f,row};x+=3.15*f;
 r.rackValue={x,y+.1*f,2.7*f,1.5*f};x+=3.55*f;
 r.floor={x,y,3.3*f,row};x+=3.55*f;
 r.floorValue={x,y+.1*f,2.7*f,1.5*f};return r;
}
}
