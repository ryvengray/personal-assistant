#!/usr/bin/env python3
"""Download public dictionary exports and build the app's offline SQLite resource.

Python standard library only. Retains source hashes and sentence attribution.
Raw downloads stay in --cache; the app never accesses these URLs at runtime.
"""
import argparse
import bz2
import concurrent.futures
import csv
import datetime
import gzip
import hashlib
import json
import pathlib
import re
import sqlite3
import urllib.request
import uuid

def validate(path, name):
    opener = bz2.open if name.endswith(".bz2") else gzip.open if name.endswith(".gz") else None
    if opener:
        with opener(path, "rb") as stream:
            while stream.read(1024 * 1024):
                pass

SOURCES = {
    "ecdict.csv": "https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv",
    "ECDICT-LICENSE.txt": "https://raw.githubusercontent.com/skywind3000/ECDICT/master/LICENSE",
    "cedict.gz": "https://www.mdbg.net/chinese/export/cedict/cedict_1_0_ts_utf-8_mdbg.txt.gz",
    "cmn.bz2": "https://downloads.tatoeba.org/exports/per_language/cmn/cmn_sentences_detailed.tsv.bz2",
    "eng.bz2": "https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences_detailed.tsv.bz2",
    "links.bz2": "https://downloads.tatoeba.org/exports/per_language/cmn/cmn-eng_links.tsv.bz2",
}

def download(cache, name, url):
    path = cache / name
    if path.exists():
        try:
            validate(path, name)
        except (EOFError, OSError):
            path.rename(cache / (name + ".invalid-" + uuid.uuid4().hex))
    if not path.exists():
        print("Downloading", name, flush=True)
        request = urllib.request.Request(url, headers={"User-Agent": "PersonalAssistant-DictionaryBuilder/1.0"})
        temporary = path.with_suffix(path.suffix + ".part")
        with urllib.request.urlopen(request, timeout=180) as response, temporary.open("wb") as out:
            while chunk := response.read(1024 * 1024):
                out.write(chunk)
        validate(temporary, name)
        temporary.replace(path)
    print("Ready", name, path.stat().st_size, flush=True)
    return {"file": name, "url": url, "sha256": hashlib.file_digest(path.open("rb"), "sha256").hexdigest()}

def sentences(path, wanted):
    result = {}
    with bz2.open(path, "rt", encoding="utf-8") as source:
        for row in csv.reader(source, delimiter="\t", quoting=csv.QUOTE_NONE):
            if len(row) >= 4 and int(row[0]) in wanted:
                result[int(row[0])] = (row[2], row[3])
    return result

def build(cache, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = cache / ("dictionary-" + uuid.uuid4().hex + ".building.sqlite")
    if temporary.exists():
        raise RuntimeError(f"Previous partial build exists: {temporary}; inspect before removing")
    db = sqlite3.connect(temporary)
    db.executescript("""
        PRAGMA user_version=1;
        CREATE TABLE english(id INTEGER PRIMARY KEY, word TEXT NOT NULL, key TEXT NOT NULL,
          phonetic TEXT NOT NULL, translation TEXT NOT NULL, definition TEXT NOT NULL, rank INTEGER NOT NULL);
        CREATE TABLE forms(form TEXT NOT NULL, entry_id INTEGER NOT NULL);
        CREATE TABLE chinese(id INTEGER PRIMARY KEY, simplified TEXT NOT NULL, traditional TEXT NOT NULL,
          pinyin TEXT NOT NULL, translation TEXT NOT NULL);
        CREATE TABLE examples(id INTEGER PRIMARY KEY, english TEXT NOT NULL, chinese TEXT NOT NULL,
          english_id INTEGER NOT NULL, chinese_id INTEGER NOT NULL, english_author TEXT NOT NULL, chinese_author TEXT NOT NULL);
        CREATE VIRTUAL TABLE examples_fts USING fts5(english, content='examples', content_rowid='id', tokenize='unicode61');
    """)
    with (cache / "ecdict.csv").open(encoding="utf-8-sig", newline="") as source:
        for row in csv.DictReader(source):
            word = row["word"].strip()
            if not word or not row["translation"].strip():
                continue
            ranks = [int(row.get(k) or 0) for k in ("bnc", "frq")]
            rank = min((n for n in ranks if n > 0), default=999999)
            cur = db.execute("INSERT INTO english(word,key,phonetic,translation,definition,rank) VALUES(?,?,?,?,?,?)",
                (word, word.lower(), row["phonetic"], row["translation"].replace("\\n", "\n"), row["definition"].replace("\\n", "\n"), rank))
            for change in (row.get("exchange") or "").split("/"):
                tag, _, form = change.partition(":")
                if tag in ("p", "d", "i", "3", "r", "t", "s") and form:
                    db.execute("INSERT INTO forms VALUES(?,?)", (form.lower(), cur.lastrowid))
    print("English imported", flush=True)
    pattern = re.compile(r"^(\S+) (\S+) \[(.*?)\] /(.*)/$")
    with gzip.open(cache / "cedict.gz", "rt", encoding="utf-8-sig") as source:
        for line in source:
            match = pattern.match(line.strip())
            if match:
                traditional, simplified, pinyin, definitions = match.groups()
                db.execute("INSERT INTO chinese(simplified,traditional,pinyin,translation) VALUES(?,?,?,?)",
                           (simplified, traditional, pinyin, definitions.replace("/", "; ")))
    with bz2.open(cache / "links.bz2", "rt", encoding="utf-8") as source:
        links = [tuple(map(int, line.split())) for line in source if line.strip()]
    chinese = sentences(cache / "cmn.bz2", {pair[0] for pair in links})
    english = sentences(cache / "eng.bz2", {pair[1] for pair in links})
    seen = set()
    for zh_id, en_id in links:
        if zh_id not in chinese or en_id not in english:
            continue
        zh, zh_author = chinese[zh_id]
        en, en_author = english[en_id]
        # Keep short examples with traceable authors; no machine-generated additions.
        if not (2 <= len(en.split()) <= 25 and len(en) <= 220 and len(zh) <= 140):
            continue
        if not zh_author or not en_author or "\\N" in (zh_author, en_author) or (en, zh) in seen:
            continue
        seen.add((en, zh))
        db.execute("INSERT INTO examples(english,chinese,english_id,chinese_id,english_author,chinese_author) VALUES(?,?,?,?,?,?)",
                   (en, zh, en_id, zh_id, en_author, zh_author))
    db.executescript("""
        CREATE INDEX english_key ON english(key,rank);
        CREATE INDEX forms_key ON forms(form);
        CREATE INDEX chinese_simplified ON chinese(simplified);
        CREATE INDEX chinese_traditional ON chinese(traditional);
        INSERT INTO examples_fts(examples_fts) VALUES('rebuild');
        INSERT INTO examples_fts(examples_fts) VALUES('optimize');
        ANALYZE;
    """)
    counts = {table: db.execute(f"SELECT count(*) FROM {table}").fetchone()[0] for table in ("english", "chinese", "examples")}
    assert all(counts[t] > 10000 for t in counts), counts
    assert db.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    db.commit()
    db.close()
    temporary.replace(output)
    return counts

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cache", type=pathlib.Path, required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    args = parser.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        futures = [pool.submit(download, args.cache, name, url) for name, url in SOURCES.items()]
        sources = [f.result() for f in futures]
    counts = build(args.cache, args.output)
    manifest = {"built_at": datetime.datetime.now(datetime.timezone.utc).isoformat(), "counts": counts, "sources": sources,
                "database_sha256": hashlib.file_digest(args.output.open("rb"), "sha256").hexdigest()}
    args.output.with_name("dictionary-manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    args.output.with_name("ECDICT-LICENSE.txt").write_bytes((args.cache / "ECDICT-LICENSE.txt").read_bytes())
    print(json.dumps(counts), "database bytes:", args.output.stat().st_size, flush=True)

if __name__ == "__main__":
    main()
