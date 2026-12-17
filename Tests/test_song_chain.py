"""Circuit router -> real AU trace -> preset scripts -> real AU status input.

Optional --aum checks the connections and exact scripts in the private session.
Fixtures contain synthetic presets, never the user's banks.
"""
import argparse
import json
from pathlib import Path
import plistlib
from mozaic import Mozaic

ROOT=Path(__file__).resolve().parents[1]


def script(name, globals=None):
    vm=Mozaic((ROOT/'Integration'/f'{name}.txt').read_text(encoding='utf-8'),globals)
    if 'onload' in vm.events: vm.call('OnLoad')
    vm.output.clear()
    return vm


def bank(vm):
    vm.a['localhas1'][2]=vm.a['localhas1'][3]=1
    vm.a['localhas8'][2]=1
    for pc,value in ((2,80),(3,110)):
        for i in range(15):vm.a['localpreset1'][pc*15+i]=value if i<8 else -1
        vm.a['localpreset1'][pc*15+14]=10000
        vm.a['filterlocal1'][pc]=90


def fixture():
    router=script('M1');router.midi(192,15,2)
    assert router.output==[('thru',207,2,0)]
    # Circuit feedback remains encapsulated; it cannot masquerade as XONE.
    router.output.clear();router.midi(176,14,53,85)
    assert router.output==[('sendmidicc',8,0,14),('sendmidicc',8,1,53),('sendmidicc',8,2,85)]
    vm=script('M2');bank(vm);vm.call('SendLocalPresetStatus')
    payload=next(x[1:] for x in vm.output if x[0]=='sysex')
    status=[240,*map(int,payload),247]
    assert len(status)==28
    print('PASS Circuit PC passthrough and isolated feedback; actual M2 preset flags')
    return {'circuit':[207,2],'status':status}


def verify_trace(filename):
    cases=json.loads(filename.read_text(encoding='utf-8'))
    assert len(cases)==6
    for case in cases:
        m3=script('M3');vm=script('M2',m3.g);bank(vm)
        vm.v['hostrunning']=int(case['moving'])
        for event in case['events']:
            data=event['bytes'];status=data[0]
            if event['cable'] not in (1,4) or len(data)!=3 and len(data)!=2:continue
            vm.midi(status&240,status&15,data[1],data[2] if len(data)>2 else 0)
        for _ in range(150):vm.call('OnTimer');m3.call('OnTimer')
        expected=80 if case['after']==2 else 110
        assert vm.v['pchactive']==case['after'],case
        assert [vm.a['fxsent'][i] for i in range(8)]==[expected]*8,case['label']
        assert m3.g[94]==90,case['label']
        assert case['flags']==(3 if case['after']==2 else 1),case['label']
        print('PASS',case['label'],'native active',case['after'],'M2 FX',expected,'M3 ENC1',m3.g[94],'native flags',case['flags'])


def verify_session(filename):
    o=plistlib.loads(filename.read_bytes())['$objects']
    def decode(x):
        if isinstance(x,plistlib.UID):return decode(o[x.data])
        if isinstance(x,list):return [decode(v) for v in x]
        if isinstance(x,dict):
            if 'NS.keys' in x:return {decode(k):decode(v) for k,v in zip(x['NS.keys'],x['NS.objects'])}
            if 'NS.objects' in x:return decode(x['NS.objects'])
            return {k:decode(v) for k,v in x.items() if k!='$class'}
        return x
    matrix=decode(o[1]['midiMatrixState']);routes=matrix['connections']
    for source,dest in [('CoreMIDISrc:Circuit Tracks MIDI','Node:Chan0:Slot0'),
                        ('Node:Chan0:Slot0:MIDI OUT','Node:Chan1:Slot0'),
                        ('Node:Chan1:Slot0:Circuit Projects','CoreMIDIDest:Circuit Tracks MIDI'),
                        ('Node:Chan1:Slot0:Circuit Projects','Node:Chan0:Slot1'),
                        ('Node:Chan1:Slot0:Preset Song State','Node:Chan0:Slot1'),
                        ('Node:Chan0:Slot1:MIDI OUT','Node:Chan1:Slot0')]:
        assert dest in routes[source],(source,dest)
        filt=matrix['filters'][dest]
        assert filt['channelFilter']==65535 and filt['skipByType']==0,(dest,filt)
    for name,index in [('M1',176),('M2',4092),('M3',4093),('M6',4044)]:
        assert o[index]==(ROOT/'Integration'/f'{name}.txt').read_bytes(),name
    print('PASS actual AUM Circuit/BEAT/preset routes, filters and embedded scripts')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture',type=Path)
    parser.add_argument('--trace',type=Path)
    parser.add_argument('--aum',type=Path)
    args=parser.parse_args()
    data=fixture()
    if args.fixture:args.fixture.write_text(json.dumps(data),encoding='utf-8')
    if args.trace:verify_trace(args.trace)
    if args.aum:verify_session(args.aum)
