#import <Foundation/Foundation.h>
#import "../Beat4AU/Beat4Store.h"
#include <cassert>
int main(){@autoreleasepool{
 NSString *suite=[@"beat4.golden.residual." stringByAppendingString:NSUUID.UUID.UUIDString];
 NSUserDefaults *d=[[NSUserDefaults alloc]initWithSuiteName:suite];
 NSMutableDictionary *songs=[NSMutableDictionary new];
 for(int n=0;n<28;++n){NSString *k=[NSString stringWithFormat:@"%d",n];songs[k]=@{@"title":[NSString stringWithFormat:@"TEST %d",n],@"bpm":@(100+n),@"sub":@(n%12),@"scaleMode":n%2?@"maj":@"min",@"rack":beat4::koalaRacks()[n%8],@"floor":@(n%5),@"steps":@(n%2?32:16),@"queue":@(n%4),@"pcMode":@(-1),@"rampBars":@(4+n%5),@"rampEnabled":@(n%2==0),@"relayEnabled":@(n%2==1),@"relayBars":@(1+n%15),@"relayFadeBars":@(1+n%24),@"padColor":beat4::rampPaletteNames()[n%8]};}
 beat4::writeSongStore(d,songs);auto initial=beat4::loadSongStore(d);assert(initial.count==28);
 NSError *err=nil;auto first=beat4::configurationData(initial,nil,&err);assert(first&&!err);
 auto patch=beat4::parseConfigurationData([@"{\"format\":\"BEAT4_CONFIG\",\"version\":2,\"songs\":[{\"song\":1,\"name\":\"EDITED\"}]}" dataUsingEncoding:NSUTF8StringEncoding],&err);
 assert(patch&&!err);auto updated=beat4::mergeSongPatches(initial,patch[@"songs"]);beat4::writeSongStore(d,updated);auto restored=beat4::loadSongStore(d);
 assert(restored.count==28&&[restored[@"0"][@"title"] isEqual:@"EDITED"]);
 for(int n=1;n<28;++n){NSString *k=[NSString stringWithFormat:@"%d",n];assert([restored[k] isEqual:initial[k]]);}
 auto encoded=beat4::configurationData(restored,nil,&err);assert(encoded&&!err);auto parsed=beat4::parseConfigurationData(encoded,&err);
 assert(parsed&&!err&&[parsed[@"songs"] count]==28);auto old=beat4::parseConfigurationData(first,&err);
 for(int n=1;n<28;++n){NSString *k=[NSString stringWithFormat:@"%d",n];assert([parsed[@"songs"][k] isEqual:old[@"songs"][k]]);}
 puts("PASS SON-003 28 SONG fixture, 27 untouched after partial edit, NSUserDefaults reload and export");
 auto added=beat4::mergeSongPatches(restored,@{@"28":@{@"title":@"NEW"}});
 assert(beat4::songRampBars(added[@"28"])==4&&beat4::songRampEnabled(added[@"28"]));
 assert(!beat4::songRampEnabled(added[@"1"])&&beat4::songRampBars(added[@"1"])==5);
 beat4::writeSongStore(d,added);auto reopened=beat4::loadSongStore(d);
 assert(beat4::songRampBars(reopened[@"28"])==4&&beat4::songRampEnabled(reopened[@"28"])&&!beat4::songRampEnabled(reopened[@"1"])&&beat4::songRampBars(reopened[@"1"])==5);
 puts("PASS BPM-008 native store default ON 4 BAR and explicit OFF preserved across reopen");
 [d removePersistentDomainForName:suite];
}}
