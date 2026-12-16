"""Focused GOLDEN regressions against the exact scripts embedded in AUM."""
import os
import pathlib
import unittest
from mozaic import Mozaic

ROOT = pathlib.Path(__file__).resolve().parents[1]


def load(name, globals=None):
    vm = Mozaic((pathlib.Path(os.environ.get('BEAT4_SCRIPT_DIR', ROOT / 'Integration')) / (name+'.txt')).read_text(encoding='utf-8'), globals)
    vm.call('OnLoad')
    vm.output.clear()
    return vm


def local(vm, pc=2, value=100):
    vm.a['localhas1'][pc] = 1
    for i in range(15): vm.a['localpreset1'][pc*15+i] = value if i < 8 else -1
    vm.a['localpreset1'][pc*15+14] = 12000
    vm.a['filterlocal1'][pc] = 90


class Presets(unittest.TestCase):
    def test_empty_recall_keeps_live(self):
        vm = load('M2')
        vm.v.update(sceneactive=3, scenepch=2, mix=.4, target=.4, manualrecallticks=-1)
        vm.call('SceneRecall')
        for _ in range(140): vm.call('OnTimer')
        self.assertEqual(vm.v['mix'], .4)
        self.assertFalse(any(x[0] in ('sendmidicc','sendmidipitchbend') for x in vm.output))

    def test_empty_recall_does_not_interrupt_existing_curve(self):
        vm=load('M2');local(vm);vm.v.update(hostrunning=1,pchactive=1,pchqueued=2,autooverride=-1)
        vm.midi(224,0,0,0);vm.midi(224,0,0,64)
        before=vm.a['fxtarget'][1]
        vm.midi(144,14,39,127);vm.midi(128,14,39,0) # empty GLOBAL4
        vm.midi(224,0,0,96)
        self.assertGreater(vm.a['fxtarget'][1],before)
        vm.midi(224,0,126,127)
        self.assertEqual(vm.a['fxtarget'][1],100)

    def test_stopped_local_commits_and_survives_stop(self):
        vm = load('M2'); local(vm)
        vm.midi(192,15,2)
        self.assertEqual([x for x in vm.output if x[0]=='sendmidicc'],
                         [('sendmidicc',10,80+i,100) for i in range(8)])
        self.assertEqual(vm.g[95], 218)
        vm.call('OnHostStop')
        self.assertEqual(vm.g[95], 218)
        self.assertEqual([vm.a['fxsent'][i] for i in range(8)], [100]*8)

    def test_absent_local_preserves_live_without_global(self):
        vm = load('M2'); vm.a['sceneexists'][0]=1
        for i in range(8): vm.a['scenesaved'][i]=99
        vm.midi(192,15,2)
        self.assertEqual([x for x in vm.output if x[0]=='sendmidicc'], [])
        self.assertEqual(vm.g[95], -1)

    def test_queue_relay_and_manual_fx_exclusion(self):
        vm = load('M2'); local(vm)
        vm.v.update(hostrunning=1,pchactive=1,pchqueued=2,autooverride=-1)
        vm.midi(224,0,0,0)
        vm.midi(224,0,0,64)
        middle=vm.a['fxtarget'][1]
        self.assertTrue(0 < middle < 100)
        # Actual SPOT reset event excludes only its destination.
        vm.midi(144,14,48,127)
        self.assertEqual(vm.a['autogoal'][0], -1)
        vm.midi(224,15,2,127)
        vm.midi(176,1,116,2)
        vm.midi(224,0,126,127)
        self.assertLess(vm.a['fxtarget'][1],100)
        self.assertEqual(vm.a['autogoal'][0],-1)
        vm.midi(176,1,117,2)
        self.assertEqual(vm.a['fxtarget'][1],100)
        self.assertEqual(vm.a['autogoal'][0],-1)

    def test_global_and_local_save_do_not_capture_circuit_volumes(self):
        vm=load('M2');vm.v.update(sceneheld=3,pchactive=2,mix=.5,mixarmed=1)
        for i in range(8): vm.a['fxsent'][i]=i*10;vm.a['fxknown'][i]=1
        vm.call('SceneBeginSave')
        self.assertEqual(vm.a['sceneexists'][3],1)
        self.assertEqual([vm.a['scenesaved'][45+i] for i in range(8)],list(range(0,80,10)))
        self.assertEqual([vm.a['scenesaved'][45+i] for i in range(8,14)],[-1]*6)
        vm.v['sceneslot']=0;vm.call('SaveLocalPreset')
        self.assertEqual(vm.a['localhas1'][2],1)
        self.assertEqual([vm.a['localpreset1'][30+i] for i in range(8)],list(range(0,80,10)))
        self.assertEqual(vm.a['sceneexists'][0],0)

    def test_local_then_global_recall_priority(self):
        vm=load('M2');local(vm);vm.v.update(sceneactive=0,scenepch=2)
        vm.a['sceneexists'][0]=1
        for i in range(8):vm.a['scenesaved'][i]=30
        vm.call('SceneRecall');vm.v['recallratio']=1;vm.call('ApplyRecallCurve')
        self.assertEqual(vm.a['fxtarget'][0],100)
        vm.a['localhas1'][2]=0
        vm.call('SceneRecall');vm.v['recallratio']=1;vm.call('ApplyRecallCurve')
        self.assertEqual(vm.a['fxtarget'][0],30)

    def test_manual_destinations_survive_rebase(self):
        vm=load('M2');local(vm);vm.v.update(hostrunning=1,pchactive=1,pchqueued=2,autooverride=-1)
        vm.midi(224,0,0,0);vm.midi(224,0,0,64)
        vm.midi(176,14,4,50)  # manual FX1
        vm.midi(176,14,19,40) # establish physical baseline
        vm.midi(176,14,19,80) # DRY/WET movement
        vm.g[96]+=1          # actual M3 manual ENC1 generation
        self.assertEqual(vm.a['autogoal'][0],-1)
        self.assertEqual(vm.a['autogoal'][14],-1)
        vm.midi(224,0,0,32)   # updated boundary rebases the same target
        vm.midi(224,0,126,127)
        self.assertEqual(vm.a['autogoal'][0],-1)
        self.assertEqual(vm.a['autogoal'][14],-1)
        self.assertEqual(vm.a['fxtarget'][1],100)

    def test_fader1_excludes_fx_mix_and_filter(self):
        vm=load('M2');local(vm);vm.v.update(hostrunning=1,pchactive=1,pchqueued=2,autooverride=-1)
        vm.midi(224,0,0,0);vm.midi(224,0,0,64)
        vm.a['morphenabled'][1]=1;vm.a['morphslots'][1]=0
        vm.midi(176,14,16,30);vm.midi(176,14,16,60)
        self.assertEqual(vm.a['autogoal'][0],-1)
        self.assertEqual(vm.a['autogoal'][14],-1)
        self.assertEqual([vm.a['autogoal'][i] for i in range(8)],[-1]*8)
        self.assertEqual(vm.v['filterrecallgesture'],-1)

    def test_backup_primary_priority_and_missing_recovery(self):
        vm=load('M2'); backup=load('M6',vm.g); local(vm)
        vm.v.update(bprecord=10,bpreply=3);vm.g[1]=10
        for i in range(3,19):vm.g[i]=12
        vm.call('BackupReadReply')
        self.assertEqual(vm.a['localpreset1'][30],100)
        # Real write/read mailbox against M6, followed by recovery in new M2.
        vm.call('BackupReadPrimary')
        for i in range(16):vm.g[i+3]=vm.a['bpframe'][i]
        vm.g[0]=2;backup.call('OnTimer');self.assertEqual(vm.g[0],5)
        restored=load('M2',vm.g);vm.g[0]=1;vm.g[1]=10;backup.call('OnTimer')
        restored.v.update(bprecord=10,bpreply=vm.g[0]);restored.call('BackupReadReply')
        self.assertEqual(restored.a['localpreset1'][30],100)
        self.assertEqual(restored.a['filterlocal1'][2],90)


class Circuit(unittest.TestCase):
    def test_son4_only_drum4_on_channel_15(self):
        vm=load('M3');vm.midi(176,14,15,85)
        self.assertEqual([x for x in vm.output if x[0]=='sendmidicc'],[('sendmidicc',14,53,85)])
        self.assertEqual(vm.a['liveknown'][5],0)
        self.assertEqual(vm.a['liveknown'][6],0)

    def test_other_channels_and_drums_mapping(self):
        vm=load('M3')
        for track,channel,cc in [(0,15,12),(1,15,14),(2,15,13),(3,15,15),
                                 (4,14,12),(5,14,23),(6,14,45),(7,14,53)]:
            vm.output.clear();vm.v['trackindex']=track;vm.a['tracklevels'][track]=60
            vm.call('SendTrackVolume')
            self.assertIn(('sendmidicc',channel,cc,60),vm.output)

    def test_stopped_filter_mailbox_and_manual_exclusion(self):
        vm=load('M3');vm.g[95]=218;vm.call('OnHostStop');vm.call('OnTimer')
        self.assertIn(('sendmidicc',15,74,90),vm.output)
        vm.output.clear();vm.g[95]=100;vm.midi(176,14,0,1)
        vm.call('OnTimer')
        self.assertNotIn(('sendmidicc',15,74,100),vm.output)


if __name__ == '__main__': unittest.main()
