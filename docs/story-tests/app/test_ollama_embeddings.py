"""Backlog story B.1. Destination: tests/unit/services/test_ollama_embeddings.py

Defines the interface to build: an Ollama client with the same two methods as JinaEmbeddingsClient,
chosen by the setting EMBEDDINGS__PROVIDER (jina by default).
"""

import json

import httpx
import pytest
from src.config import Settings
from src.services.embeddings.factory import make_embeddings_client


@pytest.fixture
def client():
    from src.services.embeddings.ollama_client import OllamaEmbeddingsClient

    def answer(request):
        body = json.loads(request.content)
        texts = body["input"] if isinstance(body["input"], list) else [body["input"]]
        return httpx.Response(200, json={"embeddings": [[float(len(text))] * 1024 for text in texts]})

    client = OllamaEmbeddingsClient(base_url="http://ollama:11434", model="embed-model")
    client.client = httpx.AsyncClient(transport=httpx.MockTransport(answer))
    return client


async def test_passages_keep_their_order_across_batches(client):
    vectors = await client.embed_passages(["a", "bb", "ccc"], batch_size=2)
    assert [vector[0] for vector in vectors] == [1.0, 2.0, 3.0]


async def test_query_has_the_dimension_the_index_expects(client):
    assert len(await client.embed_query("question")) == 1024


async def test_server_error_is_raised(client):
    client.client = httpx.AsyncClient(transport=httpx.MockTransport(lambda _: httpx.Response(500)))
    with pytest.raises(httpx.HTTPError):
        await client.embed_query("question")


def test_ollama_is_selected_by_setting_without_a_jina_key(monkeypatch):
    monkeypatch.setenv("EMBEDDINGS__PROVIDER", "ollama")
    monkeypatch.setenv("JINA_API_KEY", "")
    assert type(make_embeddings_client(Settings())).__name__ == "OllamaEmbeddingsClient"


def test_jina_stays_the_default(monkeypatch):
    monkeypatch.delenv("EMBEDDINGS__PROVIDER", raising=False)
    monkeypatch.setenv("JINA_API_KEY", "test")
    assert type(make_embeddings_client(Settings())).__name__ == "JinaEmbeddingsClient"
