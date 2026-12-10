#!/usr/bin/env python3
"""Verify a detached release authorization. No private contract or test data in Git."""
import argparse
import base64
import datetime
import json
import os
import re
import subprocess
import tempfile
from pathlib import Path

def demand(ok, message):
    if not ok:
        raise ValueError(message)

def sha(value, size=64):
    return isinstance(value, str) and re.fullmatch("[0-9a-f]{%d}" % size, value) is not None

def decode(value, label):
    demand(isinstance(value, str) and bool(value.strip()), label + " missing")
    return base64.b64decode(value, validate=True)

def unique_pairs(items):
    result = {}
    for key, value in items:
        demand(key not in result, "duplicate JSON key")
        result[key] = value
    return result

def verify(receipt, signature, key, commit, reference, phase, now=None):
    demand(sha(commit, 40) and sha(reference), "trusted commit/reference missing or invalid")
    demand(phase in ("ready", "validated"), "invalid phase")
    with tempfile.TemporaryDirectory() as work:
        root = Path(work)
        for name, value in (("receipt", receipt), ("signature", signature), ("key", key)):
            (root / name).write_bytes(value)
        result = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(root/"key"),
                                 "-signature", str(root/"signature"), str(root/"receipt")],
                                capture_output=True)
        demand(result.returncode == 0, "invalid authorization signature")
    obj = json.loads(receipt, object_pairs_hook=unique_pairs)
    demand(obj.get("schema") == 1, "unsupported receipt schema")
    demand(obj.get("commit") == commit, "receipt belongs to another commit")
    demand(obj.get("reference") == reference, "receipt belongs to another GOLDEN")
    demand(obj.get("phase") == phase, "receipt phase mismatch")
    demand(sha(obj.get("evidence")) and sha(obj.get("scope")) and sha(obj.get("documentation")),
           "evidence, scope or documentation digest missing")
    artifacts = obj.get("artifacts")
    demand(isinstance(artifacts, dict) and set(artifacts) == {"BEAT", "AUM", "RELAY", "DUCK"},
           "complete compatible lot required")
    demand(all(sha(x) for x in artifacts.values()), "invalid artifact digest")
    expiry = datetime.datetime.fromisoformat(obj["expires"].replace("Z", "+00:00"))
    now = now or datetime.datetime.now(datetime.timezone.utc)
    demand(expiry.tzinfo is not None and now < expiry <= now + datetime.timedelta(days=7),
           "authorization expired or too far in future")
    return obj

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--commit", required=True)
    parser.add_argument("--phase", choices=["ready","validated"], default="ready")
    args = parser.parse_args()
    try:
        verify(decode(os.getenv("GOLDEN_RECEIPT_B64"), "receipt"),
               decode(os.getenv("GOLDEN_SIGNATURE_B64"), "signature"),
               decode(os.getenv("GOLDEN_PUBLIC_KEY_B64"), "independent verification key"),
               args.commit, os.getenv("GOLDEN_REFERENCE_SHA256"), args.phase)
    except (ValueError, KeyError, TypeError, OSError, AttributeError) as e:
        print("BLOCKED: " + str(e))
        return 1
    print("PASS: signed authorization for exact commit, reference, phase and lot digests.")
    print("Does not execute musical tests; verify actual delivery bytes against authorized digests.")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
