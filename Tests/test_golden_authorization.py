#!/usr/bin/env python3
import datetime
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from golden_authorization import verify

class Authorization(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        subprocess.run(["openssl","genpkey","-algorithm","RSA","-pkeyopt","rsa_keygen_bits:2048","-out",str(self.root/"private")],check=True,capture_output=True)
        subprocess.run(["openssl","pkey","-in",str(self.root/"private"),"-pubout","-out",str(self.root/"public")],check=True,capture_output=True)
        self.key = (self.root/"public").read_bytes()
        self.commit = "a"*40
        self.reference = "b"*64
        self.now = datetime.datetime.now(datetime.timezone.utc)
        self.obj = dict(schema=1,commit=self.commit,reference=self.reference,phase="ready",
                        evidence="c"*64,scope="d"*64,documentation="e"*64,
                        artifacts={k:"f"*64 for k in ("BEAT","AUM","RELAY","DUCK")},
                        expires=(self.now+datetime.timedelta(days=1)).isoformat())

    def sign(self):
        receipt = json.dumps(self.obj).encode()
        (self.root/"receipt").write_bytes(receipt)
        subprocess.run(["openssl","dgst","-sha256","-sign",str(self.root/"private"),"-out",str(self.root/"sig"),str(self.root/"receipt")],check=True,capture_output=True)
        return receipt, (self.root/"sig").read_bytes()

    def check(self, commit=None, reference=None, phase="ready"):
        return verify(*self.sign(),self.key,commit or self.commit,reference or self.reference,phase,self.now)

    def test_valid(self):
        self.assertEqual(self.check()["commit"],self.commit)
    def test_other_commit(self):
        with self.assertRaises(ValueError): self.check(commit="c"*40)
    def test_other_reference(self):
        with self.assertRaises(ValueError): self.check(reference="d"*64)
    def test_missing_artifact(self):
        del self.obj["artifacts"]["AUM"]
        with self.assertRaises(ValueError): self.check()
    def test_missing_evidence(self):
        del self.obj["evidence"]
        with self.assertRaises(ValueError): self.check()
    def test_expired(self):
        self.obj["expires"] = self.now.isoformat()
        with self.assertRaises(ValueError): self.check()
    def test_wrong_phase(self):
        with self.assertRaises(ValueError): self.check(phase="validated")
    def test_tamper(self):
        r,s=self.sign()
        with self.assertRaises(ValueError): verify(r+b" ",s,self.key,self.commit,self.reference,"ready",self.now)

if __name__ == "__main__":
    unittest.main(verbosity=2)
