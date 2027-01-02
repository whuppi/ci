#!/usr/bin/env python3
"""Parses YAML files; refuses a key that stands twice, and an action's input nobody declares.

GitHub's runner refuses such an action when a row calls it, while a plain YAML parser
takes the last one and says nothing, so every row of a release could fail on a file
that parsed. An input an action reads and does not declare is empty on the runner, with
no word of it. Used by `make lint-actions` and the check "Action YAML parse".

Usage: parse_yaml.py <file>...
"""

import re
import sys

import yaml


class Strict(yaml.SafeLoader):
    """The safe loader, with each mapping's keys held to one each."""


def mapping(loader, node):
    first = {}
    for key_node, _ in node.value:
        key = loader.construct_object(key_node, deep=True)
        if key in first:
            raise yaml.constructor.ConstructorError(
                None, None, f"the key {key!r} stands twice, first at line {first[key]}", key_node.start_mark
            )
        first[key] = key_node.start_mark.line + 1
    return loader.construct_mapping(node, deep=True)


Strict.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)

if len(sys.argv) < 2:
    sys.exit("usage: parse_yaml.py <file>...")
bad = 0
for path in sys.argv[1:]:
    try:
        with open(path, encoding="utf-8") as file:
            text = file.read()
        document = yaml.load(text, Strict)
    except yaml.YAMLError as error:
        bad += 1
        print(f"::error file={path}::{path}: {' '.join(str(error).split())}", file=sys.stderr)
        continue
    if not path.endswith("action.yml"):
        continue
    code = re.sub(r"(?m)^\s*#.*$", "", text)
    for name in sorted(set(re.findall(r"\binputs\.([A-Za-z0-9_-]+)", code)) - set(document.get("inputs") or {})):
        bad += 1
        print(f"::error file={path}::{path}: reads inputs.{name}, which it does not declare", file=sys.stderr)
if bad:
    sys.exit(1)
print(f"YAML parse: OK ({len(sys.argv) - 1} files)")
