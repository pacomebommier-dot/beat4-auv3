import csv, json, tempfile, subprocess, unittest
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Tools'))
from golden_dossier import check, digest, sha, COLS

class Gate(unittest.TestCase):
    def setUp(self):
        temp=tempfile.TemporaryDirectory();self.addCleanup(temp.cleanup);self.p=Path(temp.name)
        self.ref=self.p/'ref';self.ref.mkdir();self.root=self.p/'lot';self.root.mkdir();self.repo=self.p/'repo';self.repo.mkdir()
        def git(*args):return subprocess.check_output(['git','-C',str(self.repo),*args],stderr=subprocess.PIPE).decode().strip()
        git('init','-q');git('config','user.name','Test');git('config','user.email','test@example.invalid');(self.repo/'code.txt').write_text('base');git('add','.');git('commit','-qm','base');self.base=git('rev-parse','HEAD');(self.repo/'code.txt').write_text('fix');git('add','.');git('commit','-qm','fix');self.commit=git('rev-parse','HEAD');self.git=git
        self.row=dict(zip(COLS,['T-001','Test','Confirmé','fixture','Expected','Test case','A+P','Bloquant']))
        self.retired=dict(zip(COLS,['T-002','Test','Retiré','fixture','Retired','No test','N/A','Historique']))
        self.matrix=self.ref/'03_GOLDEN_V00_MATRICE_NON_REGRESSION.csv'
        self.write_rows([self.row,self.retired])
        f=self.ref/'01_GOLDEN_V00_CONTRAT_FONCTIONNEL.md';f.write_text('**T-001** — Expected\n**T-002** — Retired\n')
        self.manifest='08_GOLDEN_V00_EMPREINTES.json';self.put(self.ref/self.manifest,{'version':'V00','rules':{r['ID']:digest(r) for r in [self.row,self.retired]},'protected_files':{f.name:sha(f)}});self.trusted=sha(self.ref/self.manifest)
        arts={}
        for k in ('BEAT','AUM','RELAY','DUCK'):
            p=self.root/(k+'.bin');p.write_text(k);arts[k]={'file':p.name,'sha256':sha(p),'version':'0.0.0'}
        self.lot_id=digest({'reference':self.trusted,'commit':self.commit,'artifacts':{k:v['sha256'] for k,v in arts.items()}})
        self.lot=dict(schema=1,commit=self.commit,base_commit=self.base,reference=self.trusted,artifacts=arts,lot_id=self.lot_id,documents={})
        self.scope=dict(base_commit=self.base,commit=self.commit,reference=self.trusted,decision='fixture',rollback='base',out_of_scope=['all other files'],fixes=[dict(id='FIX-1',reproduction='before',expected='after',test_plan='test',dependencies=['none'],rule_ids=['T-001'],allowed_paths=['code.txt'])],changed_paths=['code.txt'])
        self.doc('scope',self.scope)
        self.documentation=dict(lot_id=self.lot_id,reference=self.trusted,change_type='fix',journal='entry',matrix='entry',tests='assertion',golden_delta='none',drive_index='unchanged verified',review='fixture')
        self.doc('documentation',self.documentation)
        for name in ('recipe','aum_audit','ci_report'):
            self.doc(name,dict(lot_id=self.lot_id,reference=self.trusted,summary='fixture',review='test reviewer',status='PASS',scenarios=['scenario']))
        self.proofs=dict(lot_id=self.lot_id,reference=self.trusted,commit=self.commit,rules={'T-001':{'applicable':True,'P':{'status':'NON TESTÉ'}},'T-002':{'status':'RETIRED'}})
        self.proof('A');self.save()
    def put(self,p,obj):p.write_text(json.dumps(obj,ensure_ascii=False),encoding='utf-8')
    def write_rows(self,rows):
        with self.matrix.open('w',newline='',encoding='utf-8-sig') as f:w=csv.DictWriter(f,fieldnames=COLS,delimiter=';');w.writeheader();w.writerows(rows)
    def doc(self,name,obj):
        p=self.root/(name+'.json');self.put(p,obj);self.lot['documents'][name]={'file':p.name,'sha256':sha(p)}
    def proof(self,level,stale=False):
        p=self.root/(level+'.json');self.put(p,dict(lot_id='old' if stale else self.lot_id,reference=self.trusted,commit=self.commit,review='reviewer',observations={'T-001':dict(level=level,status='PASS',assertion='a',observed='b',trace='trace')}));self.proofs['rules']['T-001'][level]=dict(status='PASS',file=p.name,sha256=sha(p))
    def save(self):self.put(self.root/'lot.json',self.lot);self.put(self.root/'proofs.json',self.proofs)
    def run_gate(self,phase='ready'):self.save();return check(self.ref,self.manifest,self.trusted,self.root,self.repo,self.base,phase)
    def blocked(self,term,phase='ready'):
        errors,receipt=self.run_gate(phase);self.assertIsNone(receipt);self.assertIn(term,'\n'.join(errors))
    def test_ready(self):errors,r=self.run_gate();self.assertEqual(errors,[]);self.assertEqual(r['phase'],'ready')
    def test_physical_required_for_validated(self):self.blocked('P missing PASS','validated')
    def test_validated(self):self.proof('P');self.lot['explicit_user_validation']='fixture validation';self.assertEqual(self.run_gate('validated')[0],[])
    def test_missing_rule(self):del self.proofs['rules']['T-001'];self.blocked('ID set')
    def test_ko(self):self.proofs['rules']['T-001']['A']['status']='KO';self.blocked('A KO')
    def test_stale(self):self.proof('A',stale=True);self.blocked('stale evidence')
    def test_changed_binary(self):(self.root/'AUM.bin').write_text('different');self.blocked('artifact digest mismatch')
    def test_scope(self):self.scope['fixes'][0]['allowed_paths']=['other'];self.doc('scope',self.scope);self.blocked('out-of-scope paths')
    def test_documentation(self):del self.documentation['golden_delta'];self.doc('documentation',self.documentation);self.blocked('golden_delta')
    def test_missing_proof_file(self):(self.root/'A.json').unlink();self.blocked('missing/outside')
    def test_unauthorized_rule_change(self):self.row['Attendu']='weakened';self.write_rows([self.row,self.retired]);self.assertRaisesRegex(ValueError,'protected rule changed',self.run_gate)
    def test_missing_reference_rule(self):self.write_rows([self.row]);self.assertRaisesRegex(ValueError,'reference ID set changed',self.run_gate)
    def test_unsigned_functional_delta(self):self.documentation['change_type']='functional';self.doc('documentation',self.documentation);self.blocked('functional change without approved')
    def test_user_validation_required(self):self.proof('P');self.blocked('user validation missing','validated')

if __name__=='__main__':unittest.main(verbosity=2)
