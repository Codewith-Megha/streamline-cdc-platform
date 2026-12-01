#!/usr/bin/env python3
"""Parses YAML documents embedded in ConfigMaps (JMX exporter rules, CNPG
exporter queries) so a syntax error fails `make lint` / CI, not the cluster.

Usage: check-embedded-configs.py DIR...   (scans *.yaml files below each DIR)
"""

import pathlib
import sys

import yaml


def main(roots: list[str]) -> int:
    failed = False
    for root in roots:
        for path in sorted(pathlib.Path(root).rglob("*.yaml")):
            if "templates" in path.parts:  # Helm templates are not plain YAML
                continue
            for doc in yaml.safe_load_all(path.read_text(encoding="utf-8")):
                if not isinstance(doc, dict) or doc.get("kind") != "ConfigMap":
                    continue
                for key, value in (doc.get("data") or {}).items():
                    if not key.endswith((".yml", ".yaml")):
                        continue
                    name = f"{path}: {doc['metadata']['name']}/{key}"
                    try:
                        parsed = yaml.safe_load(value)
                        if not isinstance(parsed, dict):
                            raise ValueError("expected a mapping at the top level")
                    except (yaml.YAMLError, ValueError) as exc:
                        print(f"FAIL {name}: {exc}")
                        failed = True
                    else:
                        print(f"ok   {name}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:] or ["gitops", "observability"]))
