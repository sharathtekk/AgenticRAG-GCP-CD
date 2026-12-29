"""Story 3.2. Destination: tests/unit/services/test_reindex.py

Defines the interface to build:
    src.services.indexing.reindex.reindex_all(repository, indexing_service, batch_size=50) -> dict
"""

from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock

import pytest


def make_papers(count):
    fields = {"title": "T", "authors": [], "abstract": "A", "categories": [], "published_date": None, "sections": None}
    return [SimpleNamespace(id=i, arxiv_id=f"p{i}", raw_text="text", **fields) for i in range(count)]


def make_repository(papers):
    return Mock(get_papers_with_raw_text=lambda limit=100, offset=0: papers[offset : offset + limit])


def make_service(errors_per_batch=0):
    async def index(papers, replace_existing=False):
        return {
            "papers_processed": len(papers),
            "total_chunks_created": len(papers) * 2,
            "total_chunks_indexed": len(papers) * 2,
            "total_embeddings_generated": len(papers) * 2,
            "total_errors": errors_per_batch,
        }

    return Mock(index_papers_batch=AsyncMock(side_effect=index))


@pytest.fixture
def reindex_all():
    from src.services.indexing.reindex import reindex_all

    return reindex_all


async def test_every_paper_is_indexed_once_across_batches(reindex_all):
    service = make_service()
    stats = await reindex_all(make_repository(make_papers(5)), service, batch_size=2)
    calls = service.index_papers_batch.call_args_list
    sent = [paper["arxiv_id"] for call in calls for paper in (call.kwargs.get("papers") or call.args[0])]
    assert sorted(sent) == ["p0", "p1", "p2", "p3", "p4"]
    assert stats["papers_processed"] == 5
    assert stats["total_chunks_indexed"] == 10


async def test_existing_chunks_are_replaced_not_duplicated(reindex_all):
    service = make_service()
    await reindex_all(make_repository(make_papers(1)), service)
    assert service.index_papers_batch.call_args.kwargs["replace_existing"] is True


async def test_empty_database_is_not_an_error(reindex_all):
    stats = await reindex_all(make_repository([]), make_service())
    assert stats["papers_processed"] == 0
    assert stats["total_errors"] == 0


async def test_errors_are_added_up(reindex_all):
    stats = await reindex_all(make_repository(make_papers(4)), make_service(errors_per_batch=1), batch_size=2)
    assert stats["total_errors"] == 2
