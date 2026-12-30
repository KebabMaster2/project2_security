import csv, hashlib, json
from pathlib import Path

def load_json(p, default=None):
    try:
        return json.loads(Path(p).read_text())
    except (OSError, ValueError):
        return default

def jsonl(p):
    try:
        return [json.loads(l) for l in Path(p).read_text().splitlines() if l.strip()]
    except (OSError, ValueError):
        return []

def sha256(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()

def http_rows(run):
    p = Path(run) / "pcap" / "http-requests.tsv"
    if not p.exists():
        return []
    with p.open() as f:
        return list(csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE))
