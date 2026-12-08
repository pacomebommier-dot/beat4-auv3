#import <Foundation/Foundation.h>
#import "../Beat4AU/Beat4Config.h"
#include <cassert>
static NSData *json(id x){return [NSJSONSerialization dataWithJSONObject:x options:0 error:nil];}
static NSDictionary *parse(id x){NSError *e=nil;auto p=beat4::parseConfigurationData(json(x),&e);assert(p&&!e);return p;}
int main(){@autoreleasepool{
 auto patch=parse(@{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"name":@"TEST",@"bpm":@240,@"sub":@"Ré"},@{@"song":@64,@"sub":@"Do♯"}]});
 assert([patch[@"songs"][@"0"][@"sub"] intValue]==2);
 assert([patch[@"songs"][@"63"][@"sub"] intValue]==1);
 auto merged=beat4::mergeSongPatches(@{@"0":@{@"steps":@32,@"queue":@8},@"7":@{@"title":@"KEEP",@"bpm":@123}},patch[@"songs"]);
 assert([merged[@"0"][@"bpm"] intValue]==240&&[merged[@"0"][@"steps"] intValue]==32);
 assert([merged[@"0"][@"queue"] intValue]==8&&[merged[@"7"][@"title"] isEqual:@"KEEP"]);
 NSError *e=nil;auto bytes=beat4::configurationData(merged,nil,&e);assert(bytes&&!e);
 auto back=beat4::parseConfigurationData(bytes,&e);assert(back&&!e);
 assert([back[@"songs"][@"0"][@"title"] isEqual:@"TEST"]);
 assert([back[@"songs"][@"0"][@"scaleMode"] isEqual:@"min"]);
 assert([back[@"songs"][@"0"][@"rack"] isEqual:@"A1"]);
 assert([back[@"songs"][@"0"][@"floor"] intValue]==0);
 auto koala=parse(@{@"format":@"BEAT4_CONFIG",@"version":@2,@"songs":@[@{@"song":@1,@"sub":@"Ré maj",@"rack":@"D2",@"floor":@3}]});
 e=nil;
 auto koalaData=beat4::configurationData(koala[@"songs"],nil,&e);assert(koalaData&&!e);
 auto restored=beat4::parseConfigurationData(koalaData,&e)[@"songs"][@"0"];assert(restored&&!e);
 assert([restored[@"sub"] intValue]==2&&[restored[@"scaleMode"] isEqual:@"maj"]);
 assert([restored[@"rack"] isEqual:@"D2"]&&[restored[@"floor"] intValue]==3);
 for(id invalidFloor in @[@(-1),@5,@1.5,@YES]){
  e=nil;
  auto invalid=@{@"format":@"BEAT4_CONFIG",@"version":@2,@"songs":@[@{@"song":@1,@"floor":invalidFloor}]};
  assert(!beat4::parseConfigurationData(json(invalid),&e)&&e);
 }

 auto set=parse(@{@"format":@"BEAT4_CONFIG",@"version":@1,@"set":@{@"slots":@[[NSNull null],@64,@1,[NSNull null],[NSNull null],[NSNull null],[NSNull null],[NSNull null]],@"on":@YES}});
 assert([set[@"set"][@"cursor"] intValue]==1&&[set[@"set"][@"slots"][1] intValue]==63);
 // Existing app-edited names have no 160-character limit.
 NSString *longName=[@"TITLE" stringByPaddingToLength:500 withString:@"x" startingAtIndex:0];
 auto longSongs=beat4::mergeSongPatches(@{},@{@"0":@{@"title":longName}});
 e=nil;NSData *longData=beat4::configurationData(longSongs,nil,&e);assert(longData&&!e);
 auto longBack=beat4::parseConfigurationData(longData,&e);assert([longBack[@"songs"][@"0"][@"title"] isEqual:longName]);
 // Clearing the current pad preserves its traversal position; export must work.
 NSDictionary *cleared=@{@"slots":@[@(-1),@(-1),@3,@(-1),@(-1),@(-1),@(-1),@(-1)],@"on":@YES,@"cursor":@1,@"restart":@NO};
 e=nil;NSData *clearedData=beat4::configurationData(merged,cleared,&e);assert(clearedData&&!e);
 auto clearedRoundTrip=beat4::parseConfigurationData(clearedData,&e);assert([clearedRoundTrip[@"set"][@"cursor"] intValue]==1);
 auto relay=parse(@{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"relayEnabled":@YES,@"relayBars":@15,@"relayFadeBars":@24}]});
 auto withRelay=beat4::mergeSongPatches(merged,relay[@"songs"]);
 e=nil;auto relayData=beat4::configurationData(withRelay,nil,&e);assert(relayData&&!e);
 auto relayBack=beat4::parseConfigurationData(relayData,&e);assert([relayBack[@"songs"][@"0"][@"relayBars"] intValue]==15);
 assert([relayBack[@"songs"][@"0"][@"relayFadeBars"] intValue]==24&&[relayBack[@"songs"][@"0"][@"relayEnabled"] boolValue]);
 for(id invalid in @[@0,@16,@1.5,@YES]){e=nil;assert(!beat4::parseConfigurationData(json(@{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"relayBars":invalid}]}),&e)&&e);}
 e=nil;assert(!beat4::parseConfigurationData(json(@{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"relayFadeBars":@25}]}),&e)&&e);
 auto relayClear=parse(@{@"format":@"BEAT4_CONFIG",@"version":@2,@"songs":@[@{@"song":@1,@"relayBars":NSNull.null,@"relayFadeBars":NSNull.null}]});
 auto relayDefaults=beat4::mergeSongPatches(withRelay,relayClear[@"songs"]);
 assert([relayDefaults[@"0"][@"relayBars"] intValue]==1&&[relayDefaults[@"0"][@"relayFadeBars"] intValue]==1);
 assert([relayDefaults[@"0"][@"relayEnabled"] boolValue]);
 NSArray *bad=@[
  @{@"songs":@[]},
  @{@"format":@"BEAT4_CONFIG",@"version":@3,@"songs":@[]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@0,@"bpm":@120}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"bpm":@120},@{@"song":@1,@"sub":@"C"}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"bpm":@241}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"bpm":@YES}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1.5,@"sub":@"C"}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"sub":@"C MINEUR"}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"steps":@17}]},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"set":@{@"slots":@[@1],@"on":@YES}},
  @{@"format":@"BEAT4_CONFIG",@"version":@1,@"songs":@[@{@"song":@1,@"bpmm":@120}]}
 ];
 for(id b in bad){e=nil;assert(!beat4::parseConfigurationData(json(b),&e)&&e);}
 e=nil;assert(!beat4::parseConfigurationData([@"{" dataUsingEncoding:NSUTF8StringEncoding],&e)&&e);
 puts("Configuration JSON: partial merge, notes, range/duplicate/schema/type validation, SET and roundtrip PASS");
}}
