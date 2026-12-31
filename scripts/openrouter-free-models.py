#!/usr/bin/env python3
"""Free OpenRouter models that support tool calling and clear Hermes' 64K floor."""
import json
import urllib.request

with urllib.request.urlopen("https://openrouter.ai/api/v1/models", timeout=30) as r:
    models = json.load(r)["data"]

usable = [
    m for m in models
    if m["id"].endswith(":free")
    and "tools" in (m.get("supported_parameters") or [])
    and (m.get("context_length") or 0) >= 64_000
]

for m in sorted(usable, key=lambda m: -m["context_length"]):
    print(f'{m["id"]:<50}{m["context_length"]:>10,} ctx')

print(f"\n{len(usable)} free tool-calling models usable by Hermes today")
