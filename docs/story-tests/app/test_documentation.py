"""Story 3.6. Destination: tests/unit/test_documentation.py"""

import re
from pathlib import Path

from src.main import app


def test_every_endpoint_in_the_readme_exists():
    table = re.findall(r"^\| `(/[^`]*)` \| (GET|POST) \|", Path("README.md").read_text(encoding="utf-8"), re.MULTILINE)
    paths = app.openapi()["paths"]
    assert table, "the README endpoint table was not found"
    missing = [f"{method} {path}" for path, method in table if method.lower() not in paths.get(path, {})]
    assert missing == []


def test_env_example_uses_the_langfuse_names_the_app_reads():
    text = Path(".env.example").read_text(encoding="utf-8")
    for name in ("LANGFUSE__ENABLED", "LANGFUSE__HOST", "LANGFUSE__PUBLIC_KEY", "LANGFUSE__SECRET_KEY"):
        assert re.search(rf"^#?\s*{name}=", text, re.MULTILINE), f"{name} is missing"
