"""Exact mLateOn retrieval over a read-only snapshot of edition descriptions."""

import hashlib
import json
from collections import Counter
from contextlib import closing
from itertools import islice
from functools import lru_cache
from pathlib import Path
from threading import Lock

import numpy as np

from . import SearchBusy
from .. import db

MODEL = "lightonai/mLateOn"
REVISION = "bbd883ae1fadb563056ff73b1061ae8172a3fcda"
DIMENSION = 128
MAX_LENGTH = 512
FORMAT = {"version": 2, "model": MODEL, "revision": REVISION, "max_length": MAX_LENGTH}


def digest(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


class Encoder:
    def __init__(self):
        import torch
        from sentence_transformers import MultiVectorEncoder

        device = "cpu"
        if torch.cuda.is_available():
            device = "cuda"
        elif torch.backends.mps.is_available():
            device = "mps"
        self.model = MultiVectorEncoder(
            MODEL, revision=REVISION, local_files_only=True, device=device,
            model_kwargs={"dtype": torch.float32 if device == "cpu" else torch.float16,
                          "attn_implementation": "sdpa"},
        )
        # MultiVectorEncoder uses task-specific lengths, not max_seq_length.
        backbone = self.model[0]
        backbone.query_length = MAX_LENGTH
        backbone.document_length = MAX_LENGTH

    def encode(self, texts, *, query=False):
        # These methods apply the checkpoint's different [Q] and [D] prefixes.
        fn = self.model.encode_query if query else self.model.encode_document
        vectors = fn(texts, batch_size=12, convert_to_numpy=True, show_progress_bar=False)
        return [np.asarray(v, dtype=np.float16) for v in vectors]


def _valid_tokens(vectors):
    return (vectors.ndim == 2 and vectors.shape[1] == DIMENSION
            and 0 < len(vectors) <= MAX_LENGTH and np.isfinite(vectors).all())


def _write_documents(path, batches):
    with (path / "rows.jsonl").open("w", encoding="utf-8") as rows, (path / "tokens.f16").open("wb") as tokens:
        for batch in batches:
            for sid, text, source, vectors in batch:
                vectors = np.asarray(vectors, dtype="<f2")
                if not _valid_tokens(vectors):
                    raise ValueError("Invalid mLateOn document tokens")
                rows.write(json.dumps([sid, len(vectors), digest(text), source]) + "\n")
                vectors.tofile(tokens)


def _source_key(source):
    return source if source and source.strip() else None


def _active_by_source(conn):
    active = Counter()
    for source, count in conn.execute("SELECT source, count(*) FROM scores WHERE deleted_at IS NULL GROUP BY source ORDER BY source"):
        active[_source_key(source)] += count
    return active


def _active_counts_digest(counts):
    # The row map cannot attest to active sources with zero indexed documents.
    pairs = sorted(counts, key=lambda pair: pair[0] or "")
    return digest(json.dumps(pairs, separators=(",", ":")))


def eligible(conn):
    rows = conn.execute("""SELECT id, search_text, source FROM scores
        WHERE deleted_at IS NULL AND rag_status IN ('templated', 'indexed')
          AND search_text IS NOT NULL ORDER BY id""")
    for sid, text, source in rows:
        if text.strip():
            yield sid, text, _source_key(source)


def build(path, reuse=None):
    prior = Index(reuse, _for_reuse=True) if reuse is not None else None
    positions = {int(sid): i for i, sid in enumerate(prior.ids)} if prior else {}
    encoder = None
    reused = 0
    encoded = 0
    expected_sources = {}
    path = Path(path)
    path.mkdir(mode=0o700, parents=True, exist_ok=False)
    with closing(db.read_only_connection()) as conn:
        # Both the denominator and the indexed documents must see the same WAL snapshot.
        conn.execute("BEGIN")
        active = _active_by_source(conn)
        rows = eligible(conn)

        def batches():
            nonlocal encoder, reused, encoded
            while batch := list(islice(rows, 96)):
                cached, fresh = [], []
                for sid, text, source in batch:
                    expected_sources[sid] = source
                    i = positions.get(sid)
                    if i is not None and prior.hashes[i] == digest(text):
                        cached.append((sid, text, source, prior.tokens[prior.offsets[i]:prior.offsets[i + 1]]))
                    else:
                        fresh.append((sid, text, source))
                reused += len(cached)
                yield cached
                if fresh:
                    if encoder is None:
                        encoder = Encoder()
                    vectors = encoder.encode([text for _, text, _ in fresh])
                    encoded += len(fresh)
                    yield ((*doc, v) for doc, v in zip(fresh, vectors, strict=True))

        _write_documents(path, batches())
    if not expected_sources:
        raise ValueError("No eligible descriptions to index")
    indexed = Counter(expected_sources.values())
    coverage_rows = [{"source": s, "indexed": indexed[s], "active": n} for s, n in active.items()]
    manifest = {**FORMAT, "count": len(expected_sources), "source_coverage": coverage_rows,
                "active_counts_sha256": _active_counts_digest(active.items())}
    ids, _, _, sources = _read_documents(path, manifest)
    if dict(zip(ids, sources, strict=True)) != expected_sources:
        raise ValueError("Written mLateOn sources differ from the build snapshot")
    # The validated manifest is the commit marker. Incomplete builds are never loadable.
    pending = path / "manifest.tmp"
    pending.write_text(json.dumps(manifest), encoding="utf-8")
    pending.rename(path / "manifest.json")
    return {"reused": reused, "encoded": encoded, "total": reused + encoded}


def coverage(path):
    """Compare the release's eligible IDs, texts and sources with the catalogue supplied now."""
    index = Index(path)
    stored_rows = {sid: (h, s) for sid, h, s in zip(index.ids.tolist(), index.hashes, index.sources, strict=True)}
    matched = missing = changed = 0
    with closing(db.read_only_connection()) as conn:
        for sid, text, source in eligible(conn):
            stored = stored_rows.pop(sid, None)
            if stored is None:
                missing += 1
            elif stored != (digest(text), source):
                changed += 1
            else:
                matched += 1
    return {"matched": matched, "missing": missing, "changed": changed, "ineligible": len(stored_rows)}


def _validate_coverage(rows, sources, active_counts_sha256):
    if not isinstance(rows, list) or not rows:
        raise ValueError("Missing mLateOn source coverage")
    indexed = Counter(sources)
    seen = set()
    for row in rows:
        if not isinstance(row, dict) or set(row) != {"source", "indexed", "active"}:
            raise ValueError("Invalid mLateOn source coverage row")
        source, n, active = row['source'], row['indexed'], row['active']
        if ((source is not None and (not isinstance(source, str) or not source.strip()))
                or source in seen or type(n) is not int or type(active) is not int or active <= 0
                or not 0 <= n <= active or n != indexed.pop(source, 0)):
            raise ValueError("Invalid mLateOn source coverage counts")
        seen.add(source)
    if indexed:
        raise ValueError("Missing indexed source in mLateOn coverage")
    if _active_counts_digest((r['source'], r['active']) for r in rows) != active_counts_sha256:
        raise ValueError("Source coverage differs from the active catalogue counts at build time")


def _read_documents(path, manifest, *, legacy=False):
    with (path / "rows.jsonl").open(encoding="utf-8") as f:
        columns = zip(*(json.loads(line) for line in f), strict=True)
        if legacy:
            ids, lengths, hashes = columns
            sources = None
        else:
            ids, lengths, hashes, sources = columns
            _validate_coverage(manifest.get("source_coverage"), sources, manifest.get("active_counts_sha256"))
    if (any(type(sid) is not int for sid in ids) or len(set(ids)) != len(ids)
            or type(manifest.get("count")) is not int or len(ids) != manifest["count"]
            or any(type(n) is not int or not 0 < n <= MAX_LENGTH for n in lengths)
            or (path / "tokens.f16").stat().st_size != sum(lengths) * DIMENSION * 2):
        raise ValueError("Invalid mLateOn row map or token file")
    return ids, lengths, hashes, sources


class Index:
    def __init__(self, path, *, _for_reuse=False):
        # Pin one release even if the operator switches the 'current' symlink while opening it.
        path = Path(path).resolve(strict=True)
        self.release = path.name
        manifest = json.loads((path / "manifest.json").read_text())
        legacy = _for_reuse and manifest.get("version") == 1
        expected = {**FORMAT, "version": 1} if legacy else FORMAT
        if type(manifest.get("version")) is not int or any(manifest.get(k) != v for k, v in expected.items()):
            raise ValueError("Incompatible mLateOn index (serving requires v2 source coverage)")
        ids, lengths, self.hashes, self.sources = _read_documents(path, manifest, legacy=legacy)
        self.source_coverage = manifest.get("source_coverage")
        self.ids = np.asarray(ids, dtype=np.int64)
        self.offsets = np.cumsum([0, *lengths], dtype=np.int64)
        tokens = np.memmap(path / "tokens.f16", dtype="<f2", mode="r")
        self.tokens = tokens.reshape(int(self.offsets[-1]), DIMENSION)

    def candidates(self, query_tokens, limit):
        query = np.asarray(query_tokens, dtype=np.float32)
        if not _valid_tokens(query):
            raise ValueError("Invalid mLateOn query")
        scores = np.empty(len(self.ids), dtype=np.float64)
        for start in range(0, len(scores), 16):
            offsets = self.offsets[start:start + 17]
            dots = self.tokens[offsets[0]:offsets[-1]].astype(np.float32) @ query.T
            maxima = np.maximum.reduceat(dots, offsets[:-1] - offsets[0], axis=0)
            scores[start:start + len(maxima)] = maxima.sum(axis=1, dtype=np.float64)
        order = np.lexsort((self.ids, -scores))
        results = []
        # Refill past deleted, ineligible, or re-templated editions; never rank old tokens
        # and hand the selector a different description for the same id.
        for start in range(0, len(order), 64):
            group = order[start:start + 64]
            rows = db.get_smart_candidate_rows(self.ids[group].tolist())
            for i in group:
                row = rows.get(int(self.ids[i]))
                if row and digest(row["content"]) == self.hashes[i]:
                    results.append({**row, "similarity": float(scores[i])})
                    if len(results) == limit:
                        return results
        return results


@lru_cache(maxsize=1)
def _backend(path):
    return Index(path), Encoder()


_search_lock = Lock()


def warm_up(path):
    with _search_lock:
        index, encoder = _backend(path)
        if not _valid_tokens(encoder.encode(["sheet music"], query=True)[0]):
            raise ValueError("Invalid mLateOn encoder output")
        db.get_smart_candidate_rows([int(index.ids[0])])
        return index


def search(path, query, limit):
    if limit < 1:
        raise ValueError("Candidate limit must be positive")
    if not _search_lock.acquire(timeout=15):
        raise SearchBusy("mLateOn candidate search is busy")
    try:
        index, encoder = _backend(path)
        return index.candidates(encoder.encode([query], query=True)[0], limit)
    finally:
        _search_lock.release()


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description="Build or check an immutable Smart Search index")
    parser.add_argument("path", type=Path, help="Index directory (must be new when building)")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--reuse", type=Path, help="Reuse matching IDs and texts from a trusted prior mLateOn build")
    mode.add_argument("--check", action="store_true", help="Check all eligible IDs and text hashes without writing")
    args = parser.parse_args()
    if args.check:
        result = coverage(args.path)
        print(json.dumps(result))
        raise SystemExit(int(any(result[k] for k in ('missing', 'changed', 'ineligible'))))
    print(json.dumps(build(args.path, reuse=args.reuse)))
