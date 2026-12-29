"""Story 3.3. Destination: tests/unit/services/test_guardrail_failure.py"""

from types import SimpleNamespace
from unittest.mock import AsyncMock, Mock

import pytest
from fastapi.testclient import TestClient
from langchain_core.messages import HumanMessage
from src import dependencies
from src.exceptions import OllamaConnectionError, OllamaException
from src.main import app
from src.services.agents.models import GuardrailScoring
from src.services.agents.nodes.guardrail_node import ainvoke_guardrail_step


def make_runtime(**ainvoke):
    llm = Mock()
    llm.with_structured_output.return_value.ainvoke = AsyncMock(**ainvoke)
    ollama = Mock(get_langchain_model=Mock(return_value=llm))
    context = SimpleNamespace(
        ollama_client=ollama, model_name="m", guardrail_threshold=60, langfuse_enabled=False, trace=None, langfuse_tracer=None
    )
    return SimpleNamespace(context=context)


STATE = {"messages": [HumanMessage(content="What is attention?")]}


async def test_model_failure_is_an_error_not_a_low_score():
    with pytest.raises(OllamaException):
        await ainvoke_guardrail_step(STATE, make_runtime(side_effect=ConnectionError("ollama is down")))


async def test_real_low_score_is_still_returned():
    runtime = make_runtime(return_value=GuardrailScoring(score=10, reason="about cooking"))
    result = await ainvoke_guardrail_step(STATE, runtime)
    assert result["guardrail_result"].score == 10


def test_api_returns_503_when_the_model_is_unavailable():
    service = Mock(ask=AsyncMock(side_effect=OllamaConnectionError("ollama is down")))
    app.dependency_overrides[dependencies.get_agentic_rag_service] = lambda: service
    try:
        response = TestClient(app).post("/api/v1/ask-agentic", json={"query": "What is attention?"})
    finally:
        app.dependency_overrides.clear()
    assert response.status_code == 503
    assert "domain" not in response.json()["detail"].lower()
