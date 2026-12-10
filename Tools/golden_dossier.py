#!/usr/bin/env python3
"""Private release dossier guard. No signing or delivery. Mechanical checks only."""
import argparse
import csv
import datetime as dt
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

COLS = ['ID', 'Famille', 'Statut de la règle', 'Source', 'Attendu', 'Scénario de test', 'Niveaux requis', 'Priorité']
COMPONENTS = {'BEAT', 'AUM', 'RELAY', 'DUCK'}

def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()

def canonical(obj):
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode()

def digest(obj):
    return hashlib.sha256(canonical(obj)).hexdigest()

def unique(items):
    d = {}
    for k,v in items:
        if k in d: raise ValueError('duplicate JSON key: '+k)
        d[k] = v
    return d

def load(path):
    return json.loads(path.read_text(encoding='utf-8-sig'), object_pairs_hook=unique)

def inside(root, name):
    p = (root / name).resolve()
    if not p.is_relative_to(root.resolve()) or not p.is_file():
        raise ValueError('missing/outside dossier file: '+str(name))
    return p

def exact_sha(v, length=64):
    return isinstance(v,str) and re.fullmatch('[0-9a-f]{%d}' % length,v) is not None

def git(repo,*args):
    return subprocess.check_output(['git','-C',str(repo),*args],stderr=subprocess.PIPE).decode().strip()

def git_paths(repo,base,commit):
    return set(filter(None,subprocess.check_output(['git','-C',str(repo),'diff','--name-only','--no-renames','-z',base,commit]).decode().split('\0')))

def reference(root, manifest_name, trusted_hash):
    mp = inside(root,manifest_name)
    if not exact_sha(trusted_hash) or sha(mp) != trusted_hash:
        raise ValueError('untrusted reference manifest')
    m = load(mp)
    for name,h in m['protected_files'].items():
        if sha(inside(root,name))!=h: raise ValueError('protected file changed: '+name)
    v = m['version']
    matrix = list(root.glob('03_GOLDEN_'+v+'_MATRICE_NON_REGRESSION.csv'))
    functional = list(root.glob('01_GOLDEN_'+v+'_CONTRAT_FONCTIONNEL.md'))
    if len(matrix)!=1 or len(functional)!=1: raise ValueError('reference matrix/functional missing or ambiguous')
    with matrix[0].open(encoding='utf-8-sig',newline='') as f:
        rows = list(csv.DictReader(f,delimiter=';'))
    ids = [r['ID'] for r in rows]
    if len(set(ids))!=len(ids) or set(ids)!=set(m['rules']): raise ValueError('reference ID set changed')
    text = functional[0].read_text(encoding='utf-8')
    for r in rows:
        i = r['ID']
        if digest({k:r[k] for k in COLS})!=m['rules'][i]: raise ValueError('protected rule changed: '+i)
        if f'**{i}** — {r["Attendu"]}' not in text: raise ValueError('matrix/contract mismatch: '+i)
    return m, {r['ID']:r for r in rows}

def check(ref,manifest,refhash,root,repo,base,phase):
    errors=[]
    def need(ok,msg):
        if not ok: errors.append(msg)
    m, rules = reference(ref,manifest,refhash)
    lot = load(inside(root,'lot.json'))
    commit = lot.get('commit')
    need(exact_sha(commit,40),'invalid commit')
    need(lot.get('reference')==refhash,'wrong reference')
    need(exact_sha(base,40) and lot.get('base_commit')==base,'wrong/untrusted source base')
    need(lot.get('schema')==1,'invalid schema')
    artifacts=lot.get('artifacts',{})
    need(set(artifacts)==COMPONENTS,'incomplete lot: BEAT/AUM/RELAY/DUCK required')
    actual={}
    for k,a in artifacts.items():
        try:
            h=sha(inside(root,a['file']))
            need(h==a['sha256'],k+' artifact digest mismatch')
            need(bool(a['version'].strip()),k+' version missing')
            actual[k]=h
        except (ValueError, KeyError, TypeError, OSError) as e: errors.append(k+': '+str(e))
    identity = digest({'reference':refhash,'commit':commit,'artifacts':actual})
    need(lot.get('lot_id')==identity,'lot identity mismatch')
    docs={}
    for name in ('scope','documentation','recipe','aum_audit','ci_report'):
        try:
            entry=lot['documents'][name]; p=inside(root,entry['file']); h=sha(p)
            need(h==entry['sha256'],name+' document digest mismatch'); docs[name]=(p,h)
        except (KeyError,ValueError,TypeError,OSError) as e: errors.append(name+': '+str(e))
    if 'scope' in docs:
        scope=load(docs['scope'][0])
        need(scope.get('base_commit')==base and scope.get('commit')==commit and scope.get('reference')==refhash,'stale scope')
        need(bool(scope.get('decision')) and bool(scope.get('rollback')) and bool(scope.get('out_of_scope')),'scope/decision/rollback incomplete')
        fixes=scope.get('fixes',[])
        need(isinstance(fixes,list) and bool(fixes),'no scoped fixes')
        allowed=set()
        for f in fixes:
            need(bool(f.get('id')) and bool(f.get('reproduction')) and bool(f.get('expected')) and bool(f.get('test_plan')) and bool(f.get('dependencies')),'incomplete FIX definition')
            need(bool(f.get('rule_ids')) and set(f.get('rule_ids',[]))<=set(rules),'unknown/missing rule IDs in FIX')
            allowed.update(f.get('allowed_paths',[]))
        try:
            need(git(repo,'rev-parse','HEAD')==commit,'checkout not exact candidate commit')
            need(not git(repo,'status','--porcelain'),'repository not clean')
            need(git(repo,'merge-base',base,commit)==base,'base not ancestor')
            changes=git_paths(repo,base,commit)
            need(changes<=allowed,'out-of-scope paths: '+', '.join(sorted(changes-allowed)))
            need(set(scope.get('changed_paths',[]))==changes,'declared diff not exact')
        except (subprocess.CalledProcessError,OSError) as e: errors.append('git diff not verified: '+str(e))
    if 'documentation' in docs:
        doc=load(docs['documentation'][0]); need(doc.get('lot_id')==identity and doc.get('reference')==refhash,'stale documentation update')
        for field in ('change_type','journal','matrix','tests','golden_delta','drive_index','review'):
            need(bool(doc.get(field)), 'documentation field missing: '+field)
        need(doc.get('change_type') in ('fix','technical','functional','governance','data'),'unknown change type')
        if doc.get('change_type')=='functional': need(bool(doc.get('explicit_user_decision')) and bool(doc.get('previous_reference')) and doc.get('previous_reference')!=refhash,'functional change without approved new GOLDEN')
    # The report contents still require human review. Digests only bind the evidence bytes.
    for name in ('recipe','aum_audit','ci_report'):
        if name in docs:
            d=load(docs[name][0]);need(d.get('lot_id')==identity and d.get('reference')==refhash,name+' stale')
            need(bool(d.get('summary')) and bool(d.get('review')),name+' missing summary/review')
            if name in ('aum_audit','ci_report'): need(d.get('status')=='PASS',name+' not PASS')
            if name=='recipe': need(bool(d.get('scenarios')), 'recipe missing scenarios')
    evp=inside(root,'proofs.json'); ev=load(evp)
    need(ev.get('lot_id')==identity and ev.get('reference')==refhash and ev.get('commit')==commit,'stale proof registry')
    by=ev.get('rules',{})
    need(set(by)==set(rules),'proof registry ID set not exact')
    for rid,row in rules.items():
        if rid not in by: continue
        record=by[rid]; levels=row['Niveaux requis']
        if levels=='N/A':
            need(record.get('status')=='RETIRED' and row['Statut de la règle'].startswith('Retiré'),rid+' invalid retired rule')
            continue
        need(record.get('applicable') is True,rid+' applicability not demonstrated; exceptions require independent decision')
        for level in levels.split('+'):
            proof=record.get(level,{})
            state=proof.get('status')
            if state=='KO': errors.append(rid+' '+level+' KO')
            required=(level=='A' or phase=='validated')
            if required: need(state=='PASS',rid+' '+level+' missing PASS')
            if state=='PASS':
                try:
                    p=inside(root,proof['file']);need(sha(p)==proof['sha256'],rid+' '+level+' proof file mismatch')
                    report=load(p)
                    need(report.get('lot_id')==identity and report.get('reference')==refhash and report.get('commit')==commit,rid+' '+level+' stale evidence')
                    observation=report.get('observations',{}).get(rid,{})
                    need(observation.get('level')==level and observation.get('status')=='PASS' and bool(observation.get('assertion')) and bool(observation.get('observed')) and bool(observation.get('trace')),rid+' '+level+' assertion/observation/trace missing')
                    need(bool(report.get('review')),rid+' '+level+' reviewer missing')
                except (ValueError,KeyError,TypeError,OSError) as e: errors.append(rid+' '+level+': '+str(e))
            elif not required: need(state=='NON TESTÉ',rid+' '+level+' invalid pending status')
    if phase=='validated': need(bool(lot.get('explicit_user_validation')),'user validation missing')
    if errors: return errors,None
    receipt={'schema':1,'commit':commit,'reference':refhash,'phase':phase,'artifacts':actual,'evidence':digest({'lot':sha(inside(root,'lot.json')),'proofs':sha(evp),'documents':{k:v[1] for k,v in docs.items()}}),'scope':docs['scope'][1],'documentation':docs['documentation'][1], 'expires':(dt.datetime.now(dt.timezone.utc)+dt.timedelta(days=1)).isoformat()}
    return [],receipt

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ('reference','dossier','repo'): p.add_argument('--'+name,required=True,type=Path)
    p.add_argument('--manifest',required=True);p.add_argument('--trusted-sha',required=True);p.add_argument('--base-commit',required=True)
    p.add_argument('--phase',choices=['ready','validated'],default='ready');p.add_argument('--receipt',type=Path)
    a=p.parse_args()
    try: errors,receipt=check(a.reference,a.manifest,a.trusted_sha,a.dossier,a.repo,a.base_commit,a.phase)
    except (ValueError,KeyError,TypeError,AttributeError,OSError,csv.Error) as e: errors,receipt=[str(e)],None
    if errors:
        for e in errors: print('BLOCKED: '+e)
        print(f'BLOCKED — {len(errors)} unresolved checks; no receipt emitted.');return 1
    print('PASS mechanical checks only. Independent review of evidence and signature required.')
    if a.receipt: a.receipt.write_text(json.dumps(receipt,sort_keys=True,indent=2)+'\n')
    return 0
if __name__=='__main__': raise SystemExit(main())
