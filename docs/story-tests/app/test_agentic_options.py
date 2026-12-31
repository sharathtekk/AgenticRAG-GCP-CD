"""Story 3.8. Destination: tests/unit/test_agentic_options.py"""

from unittest.mock import AsyncMock, Mock

import pytest
from fastapi.testclient import TestClient
from src import dependencies
from src.main import app

RESULT = {"query": "q", "answer": "a", "sources": [], "reasoning_steps": [], "retrieval_attempts": 1, "rewritten_query": None}


@pytest.fixture
def ask():
    """Post to /ask-agentic with a fake service. Returns (response, arguments the service received)."""

    def _ask(result=RESULT, **body):
        service = Mock(ask=AsyncMock(return_value=result))
        app.dependency_overrides[dependencies.get_agentic_rag_service] = lambda: service
        response = TestClient(app).post("/api/v1/ask-agentic", json={"query": "q", **body})
        return response, service.ask.call_args.kwargs

    yield _ask
    app.dependency_overrides.clear()


def test_requested_model_is_used(ask):
    assert ask(model="llama3.2:3b")[1].get("model") == "llama3.2:3b"


def test_requested_result_count_is_used(ask):
    assert ask(top_k=7)[1].get("top_k") == 7


def test_requested_search_mode_is_used(ask):
    assert ask(use_hybrid=False)[1].get("use_hybrid") is False


def test_rewritten_query_is_returned(ask):
    response, _ = ask(result={**RESULT, "rewritten_query": "better question"})
    assert response.json().get("rewritten_query") == "better question"
