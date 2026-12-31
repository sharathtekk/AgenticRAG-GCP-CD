"""Story 3.1. Destination: tests/unit/services/test_indexing_safety.py"""

import sys
from contextlib import nullcontext
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock, Mock, patch

import pytest
from src.services.indexing.hybrid_indexer import HybridIndexingService

sys.path.insert(0, str(Path.cwd() / "airflow" / "dags"))


def make_service(calls, failing=()):
    """Build a service with fakes that record the order of calls."""

    def chunk(arxiv_id, **_):
        metadata = SimpleNamespace(chunk_index=0, word_count=3, start_char=0, end_char=9, section_title="Intro")
        return [SimpleNamespace(text=arxiv_id, arxiv_id=arxiv_id, paper_id="1", metadata=metadata)]

    async def embed(texts, **_):
        calls.append(("embed", texts[0]))
        if texts[0] in failing:
            raise RuntimeError("402 Insufficient account balance")
        return [[0.0] * 1024 for _ in texts]

    def bulk_index(chunks):
        calls.append(("index", chunks[0]["chunk_data"]["arxiv_id"]))
        return {"success": len(chunks), "failed": 0}

    search = Mock()
    search.delete_paper_chunks.side_effect = lambda arxiv_id: calls.append(("delete", arxiv_id))
    search.bulk_index_chunks.side_effect = bulk_index
    return HybridIndexingService(Mock(chunk_paper=chunk), Mock(embed_passages=embed), search)


async def test_failed_embedding_keeps_existing_chunks():
    calls = []
    stats = await make_service(calls, failing={"A"}).index_papers_batch([{"arxiv_id": "A"}], replace_existing=True)
    assert ("delete", "A") not in calls
    assert stats["total_errors"] == 1


async def test_old_chunks_are_replaced_only_after_embedding():
    calls = []
    await make_service(calls).index_papers_batch([{"arxiv_id": "A"}], replace_existing=True)
    assert calls == [("embed", "A"), ("delete", "A"), ("index", "A")]


async def test_one_bad_paper_does_not_stop_the_others():
    calls = []
    papers = [{"arxiv_id": "A"}, {"arxiv_id": "B"}]
    stats = await make_service(calls, failing={"A"}).index_papers_batch(papers, replace_existing=True)
    assert stats["total_errors"] == 1
    assert stats["total_chunks_indexed"] == 1
    assert ("delete", "A") not in calls


def run_task(stats):
    """Run the Airflow task function with the indexing result replaced by stats."""
    from arxiv_ingestion import indexing

    session = MagicMock()
    session.query.return_value.filter.return_value.all.return_value = [Mock()]
    database = Mock(get_session=lambda: nullcontext(session))
    with (
        patch.object(indexing, "make_database", return_value=database),
        patch.object(indexing, "_index_papers_with_chunks", AsyncMock(return_value=stats)),
    ):
        return indexing.index_papers_hybrid()


def make_stats(indexed, errors):
    return {
        "papers_processed": 2,
        "total_chunks_created": indexed,
        "total_chunks_indexed": indexed,
        "total_embeddings_generated": indexed,
        "total_errors": errors,
    }


def test_task_fails_when_every_paper_failed():
    with pytest.raises(Exception):
        run_task(make_stats(indexed=0, errors=2))


def test_task_succeeds_when_some_papers_were_indexed():
    assert run_task(make_stats(indexed=5, errors=1))["total_errors"] == 1


def test_task_succeeds_when_papers_have_no_text():
    assert run_task(make_stats(indexed=0, errors=0))["total_chunks_indexed"] == 0
