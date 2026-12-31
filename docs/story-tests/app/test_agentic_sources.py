"""Story 3.9. Destination: tests/unit/services/test_agentic_sources.py

Runs the real agent graph with a fake model and fake search, so no services are needed.
"""

from unittest.mock import AsyncMock, Mock

import pytest
from fastapi.testclient import TestClient
from langchain_core.language_models.fake_chat_models import FakeListChatModel
from src import dependencies
from src.main import app
from src.services.agents.factory import make_agentic_rag_service
from src.services.agents.models import GradeDocuments, GuardrailScoring

URL = "https://arxiv.org/pdf/1706.03762.pdf"


class FakeModel(FakeListChatModel):
    """Accepts every question, grades every document as relevant, and gives a fixed answer."""

    def with_structured_output(self, schema, **_):
        replies = {
            GuardrailScoring: GuardrailScoring(score=90, reason="research question"),
            GradeDocuments: GradeDocuments(binary_score="yes", reasoning="relevant"),
        }
        return Mock(ainvoke=AsyncMock(return_value=replies[schema]))


@pytest.fixture
def service():
    hit = {"chunk_text": "Transformers use self-attention. " * 5, "arxiv_id": "1706.03762", "title": "Attention", "score": 0.9}
    search = Mock(search_unified=Mock(return_value={"hits": [hit, hit], "total": 2}))
    ollama = Mock(get_langchain_model=Mock(return_value=FakeModel(responses=["Self-attention."])))
    embeddings = Mock(embed_query=AsyncMock(return_value=[0.0] * 1024))
    return make_agentic_rag_service(
        opensearch_client=search, ollama_client=ollama, embeddings_client=embeddings, langfuse_tracer=None
    )


async def test_agent_answers_from_the_retrieved_paper(service):
    result = await service.ask(query="What is attention?")
    assert result["answer"] == "Self-attention."
    assert result["retrieval_attempts"] == 1


async def test_answer_lists_each_source_paper_once(service):
    result = await service.ask(query="What is attention?")
    assert result["sources"] == [URL]


def test_api_returns_the_sources(service):
    app.dependency_overrides[dependencies.get_agentic_rag_service] = lambda: service
    try:
        response = TestClient(app).post("/api/v1/ask-agentic", json={"query": "What is attention?"})
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 200, response.text
    assert response.json()["sources"] == [URL]
