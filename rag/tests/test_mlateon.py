import json
import sqlite3
from contextlib import closing
from unittest.mock import Mock

import numpy as np
import pytest
from fastapi.testclient import TestClient

from src import config, db
from src.api.main import app
from src.pipeline import mlateon, search


def tokens(*xy):
    vectors = np.zeros((len(xy), mlateon.DIMENSION), dtype=np.float16)
    vectors[:, :2] = xy
    return vectors


@pytest.fixture
def fake_encoder(monkeypatch):
    monkeypatch.setattr(mlateon, 'Encoder', lambda: Mock(encode=lambda texts, **kw: [tokens((1, 0)) for _ in texts]))


@pytest.fixture
def catalogue(tmp_path, monkeypatch):
    path = tmp_path / 'catalogue.sqlite3'
    monkeypatch.setattr(config, 'RAILS_DB_PATH', path)
    with closing(sqlite3.connect(path)) as conn, conn:
        conn.execute('''CREATE TABLE scores(id INTEGER PRIMARY KEY, title, search_text,
                     rag_status, deleted_at, source, price_usd, price_eur)''')
        conn.executemany('INSERT INTO scores(id,search_text,rag_status,deleted_at) VALUES (?,?,?,?)', [
            (1, 'two parts', 'indexed', None), (2, 'one part', 'templated', None),
            (3, 'gone', 'indexed', 'today'), (4, 'new text', 'indexed', None),
            (5, 'draft', 'pending', None), (6, '\t\n', 'templated', None),
        ])
        conn.execute("update scores set source='cpdl' where id in (1, 2, 3)")
        conn.execute("update scores set source='imslp' where id=5")
        conn.execute("update scores set source='  ', search_text='\u00a0\u3000' where id=6")
    return path


def test_ranking_refills_past_stale_editions(tmp_path, catalogue, monkeypatch):
    q = tokens((1, 0), (0, 1))
    # Higher-scoring deleted/changed/pending rows span more than one hydration batch.
    vectors = {'one part': tokens((1, 0)), 'two parts': q}
    monkeypatch.setattr(mlateon, 'Encoder', lambda: Mock(encode=lambda texts: [vectors.get(t, 2 * q) for t in texts]))
    with closing(sqlite3.connect(catalogue)) as conn, conn:
        conn.executemany("insert into scores(id,search_text,rag_status) values(?,'missing','indexed')",
                         [(i,) for i in range(100, 170)])
        conn.execute("update scores set deleted_at=null, rag_status='indexed' where id in (3, 5)")
    path = tmp_path / 'release'
    mlateon.build(path)
    with closing(sqlite3.connect(catalogue)) as conn, conn:
        conn.execute('delete from scores where id >= 100')
        conn.execute("update scores set deleted_at='today' where id=3")
        conn.execute("update scores set search_text='edited' where id=4")
        conn.execute("update scores set rag_status='pending' where id=5")
    results = mlateon.Index(path).candidates(q, 2)
    assert [(r['score_id'], r['similarity']) for r in results] == [(1, 2.0), (2, 1.0)]


def test_rebuild_reports_drift_and_only_encodes_new_or_changed_text(tmp_path, catalogue, monkeypatch):
    encode = Mock(side_effect=lambda texts: [tokens((1, 0)) for _ in texts])
    monkeypatch.setattr(mlateon, 'Encoder', lambda: Mock(encode=encode))
    old, new = tmp_path / 'old', tmp_path / 'new'
    mlateon.build(old)
    assert mlateon.Index(old).ids.tolist() == [1, 2, 4]
    with closing(sqlite3.connect(catalogue)) as conn, conn:
        conn.execute("update scores set search_text='corrected' where id=1")
        conn.execute("update scores set deleted_at='today' where id=2")
        conn.execute("update scores set rag_status='templated' where id=5")
    assert mlateon.coverage(old) == dict(matched=1, missing=1, changed=1, ineligible=1)
    encode.reset_mock()
    mlateon.build(new, reuse=old)
    encode.assert_called_once_with(['corrected', 'draft'])
    assert mlateon.coverage(new) == dict(matched=3, missing=0, changed=0, ineligible=0)


def test_health_reports_the_loaded_index_after_current_link_moves(tmp_path, catalogue, monkeypatch, fake_encoder):
    current, first, second = (tmp_path / name for name in ('current', 'first', 'second'))
    mlateon.build(first)
    with closing(sqlite3.connect(catalogue)) as conn, conn:
        conn.execute("update scores set source='imslp', rag_status='indexed' where id in (1, 5)")
    mlateon.build(second, reuse=first)
    current.symlink_to(first)
    monkeypatch.setenv('MLATEON_INDEX_PATH', str(current))
    try:
        with TestClient(app) as client:
            current.unlink()
            current.symlink_to(second)
            monkeypatch.setattr(db, 'read_only_connection', Mock(side_effect=AssertionError('health touched SQLite')))
            assert client.get('/').json()['retrieval'] == {
                'backend': 'mLateOn', 'release': 'first', 'editions': 3,
                'source_coverage': [
                    {'source': None, 'indexed': 1, 'active': 2},
                    {'source': 'cpdl', 'indexed': 2, 'active': 2},
                    {'source': 'imslp', 'indexed': 0, 'active': 1},
                ]
            }
    finally:
        mlateon._backend.cache_clear()


def test_build_counts_and_documents_share_one_snapshot(tmp_path, catalogue, monkeypatch, fake_encoder):
    with closing(sqlite3.connect(catalogue)) as conn:
        assert conn.execute('pragma journal_mode=wal').fetchone() == ('wal',)
    eligible = mlateon.eligible

    def write_between_reads(reader):
        with closing(sqlite3.connect(catalogue)) as writer, writer:
            writer.execute("update scores set source='new', rag_status='pending' where id=1")
        return eligible(reader)

    monkeypatch.setattr(mlateon, 'eligible', write_between_reads)
    path = tmp_path / 'release'
    mlateon.build(path)
    assert mlateon.Index(path).source_coverage == [
        {'source': None, 'active': 2, 'indexed': 1},
        {'source': 'cpdl', 'active': 2, 'indexed': 2},
        {'source': 'imslp', 'active': 1, 'indexed': 0},
    ]


def test_legacy_reuse_and_source_only_rebuild_never_encode(tmp_path, catalogue, monkeypatch):
    old = tmp_path / 'v1'
    old.mkdir()
    docs = [(4, 'new text', tokens((3, 0))), (1, 'two parts', tokens((1, 0), (0, 1))),
            (2, 'one part', tokens((2, -1)))]
    (old / 'manifest.json').write_text(json.dumps({**mlateon.FORMAT, 'version': 1, 'count': len(docs)}))
    (old / 'rows.jsonl').write_text(''.join(json.dumps([sid, len(v), mlateon.digest(text)]) + '\n'
                                            for sid, text, v in docs))
    (old / 'tokens.f16').write_bytes(b''.join(v.tobytes() for _, _, v in docs))
    monkeypatch.setattr(mlateon, 'Encoder', Mock(side_effect=AssertionError('unexpected encoder')))
    with pytest.raises(ValueError, match='Incompatible'):
        mlateon.Index(old)
    monkeypatch.setenv('MLATEON_INDEX_PATH', str(old))
    with pytest.raises(ValueError, match='Incompatible'), TestClient(app):
        pass
    first, second = tmp_path / 'first', tmp_path / 'second'
    assert mlateon.build(first, reuse=old) == {'reused': 3, 'encoded': 0, 'total': 3}
    with closing(sqlite3.connect(catalogue)) as conn, conn:
        conn.execute("update scores set source='imslp' where id=1")
    assert mlateon.coverage(first)['changed'] == 1
    assert mlateon.build(second, reuse=first) == {'reused': 3, 'encoded': 0, 'total': 3}
    assert mlateon.Index(second).source_coverage == [
        {'source': None, 'indexed': 1, 'active': 2},
        {'source': 'cpdl', 'indexed': 1, 'active': 1},
        {'source': 'imslp', 'indexed': 1, 'active': 2},
    ]
    expected = {sid: v.tobytes() for sid, _, v in docs}
    for path in (first, second):
        index = mlateon.Index(path)
        assert {sid: index.tokens[index.offsets[i]:index.offsets[i + 1]].tobytes()
                for i, sid in enumerate(index.ids)} == expected


@pytest.mark.parametrize('defect', ['missing', 'missing_zero', 'renamed_zero', 'wrong_active',
                                    'duplicate', 'swapped', 'too_few_active', 'boolean'])
def test_invalid_source_coverage_is_neither_servable_nor_reusable(tmp_path, catalogue, fake_encoder, defect):
    path = tmp_path / 'release'
    mlateon.build(path)
    manifest_file = path / 'manifest.json'
    manifest = json.loads(manifest_file.read_text())
    rows = manifest['source_coverage']
    if defect == 'missing':
        del manifest['source_coverage']
    elif defect == 'missing_zero':
        rows.remove({'source': 'imslp', 'indexed': 0, 'active': 1})
    elif defect == 'renamed_zero':
        next(row for row in rows if row['source'] == 'imslp')['source'] = 'another'
    elif defect == 'wrong_active':
        rows[0]['active'] += 1
    elif defect == 'duplicate':
        rows.append(rows[-1])
    elif defect == 'swapped':
        rows[0]['indexed'], rows[1]['indexed'] = rows[1]['indexed'], rows[0]['indexed']
    elif defect == 'too_few_active':
        rows[1]['active'] = 1
    else:
        rows[0]['indexed'] = True
    manifest_file.write_text(json.dumps(manifest))
    with pytest.raises(ValueError, match='coverage'):
        mlateon.Index(path)
    with pytest.raises(ValueError, match='coverage'):
        mlateon.coverage(path)
    with pytest.raises(ValueError, match='coverage'):
        mlateon.build(tmp_path / 'next', reuse=path)


def test_failed_finalization_never_publishes_manifest(tmp_path, catalogue, monkeypatch, fake_encoder):
    write = mlateon._write_documents

    def swap_two_sources(path, batches):
        write(path, batches)
        row_map = path / 'rows.jsonl'
        rows = [json.loads(line) for line in row_map.read_text().splitlines()]
        # Totals, even per-source totals, still match; the ID assignments do not.
        rows[0][3], rows[2][3] = rows[2][3], rows[0][3]
        row_map.write_text(''.join(json.dumps(row) + '\n' for row in rows))

    monkeypatch.setattr(mlateon, '_write_documents', swap_two_sources)
    path = tmp_path / 'release'
    with pytest.raises(ValueError, match='sources differ'):
        mlateon.build(path)
    assert not (path / 'manifest.json').exists()


def test_wal_reader_after_last_writer_closes_and_reopens(catalogue, monkeypatch):
    monkeypatch.setenv('MLATEON_INDEX_PATH', '/release')
    with closing(sqlite3.connect(catalogue)) as writer:
        assert writer.execute('pragma journal_mode=wal').fetchone() == ('wal',)
    assert not catalogue.with_name(catalogue.name + '-wal').exists()
    with closing(db.get_connection()) as reader:
        assert reader.execute('select search_text from scores where id=1').fetchone() == ('two parts',)
        with closing(sqlite3.connect(catalogue)) as writer, writer:
            writer.execute("update scores set search_text='updated' where id=1")
        assert reader.execute('select search_text from scores where id=1').fetchone() == ('updated',)
        with pytest.raises(sqlite3.OperationalError, match='readonly'):
            reader.execute('update scores set search_text=null')


def test_initial_and_refined_search_use_30_candidates(monkeypatch):
    monkeypatch.setenv('MLATEON_INDEX_PATH', '/release')
    retrieve = Mock(return_value=[])
    monkeypatch.setattr(mlateon, 'search', retrieve)
    monkeypatch.setattr('src.llm.factory.default_client', Mock)
    search.smart_search('violin')
    retrieve.assert_called_with('/release', 'violin', 30)
    search.smart_refine(original_query='violin', refinement='two players',
                        previous_summary='', previous_recommendations=[])
    retrieve.assert_called_with('/release', 'violin two players', 30)
