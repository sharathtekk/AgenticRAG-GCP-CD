"""Story 3.5. Destination: tests/api/test_isolated_startup.py (uses the shared "client" fixture)"""

from unittest.mock import Mock

from src.main import app


async def test_api_starts_without_redis_or_telegram(client):
    response = await client.get("/api/v1/live")
    assert response.status_code == 200
    assert isinstance(app.state.cache_client, Mock)
    assert getattr(app.state, "telegram_service", None) is None
