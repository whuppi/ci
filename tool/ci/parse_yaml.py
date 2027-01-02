#!/usr/bin/env python3
"""Parses YAML files; refuses what GitHub's runner refuses or drops and a plain parser takes.

GitHub's runner refuses such an action when a row calls it, while a plain YAML parser
takes the last one and says nothing, so every row of a release could fail on a file
that parsed. An input an action reads and does not declare is empty on the runner, with
no word of it. Of a composite action, which actionlint does not read, the runner refuses
a run step with no shell, a key its steps do not take, an expression in a description and
the secrets context, each only when a row calls it. A `steps.<id>.outputs.<name>` that
names no step, no output the used action declares, or no key of a row, is empty with no
word of it. Used by `make lint-actions` and the check "Action YAML parse".

The paths are relative to the repository's root, from which an action named by a step is
found.

Usage: parse_yaml.py <file>...
"""

import os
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

# The keys a composite action's step takes (GitHub's metadata syntax, "runs.steps").
STEP_KEYS = {"id", "if", "name", "run", "shell", "uses", "with", "env", "continue-on-error", "working-directory"}


def without_descriptions(node):
    if isinstance(node, dict):
        return {k: without_descriptions(v) for k, v in node.items() if k != "description"}
    if isinstance(node, list):
        return [without_descriptions(v) for v in node]
    return node


def composite_faults(document):
    """What the runner refuses in a composite action when a row calls it."""
    faults = []
    texts = [("description", document.get("description"))]
    for part in ("inputs", "outputs"):
        for name, spec in (document.get(part) or {}).items():
            texts.append((f"{part}.{name}.description", (spec or {}).get("description")))
    for where, text in texts:
        if text and "${{" in str(text):
            faults.append(f"{where} holds an expression, which the runner evaluates and refuses")
    for number, step in enumerate((document.get("runs") or {}).get("steps") or [], 1):
        name = step.get("id") or step.get("name") or f"step {number}"
        if "run" in step and "shell" not in step:
            faults.append(f"{name} runs a script and names no shell")
        for key in step:
            if key not in STEP_KEYS:
                faults.append(f"{name} has the key {key}, which a composite step does not take")
    text = yaml.safe_dump(without_descriptions(document.get("runs")))
    for expression in sorted(set(re.findall(r"\$\{\{[^}]*?\bsecrets\.[A-Za-z_]+", text))):
        faults.append(f"reads the secrets context, which a composite action does not have: {expression}")
    return faults


def used_action(uses):
    """The action.yml of a step's action when it is in this tree, else None."""
    match = re.match(r"(?:whuppi/ci/|\./)(actions/[^@]+?)(?:@.*)?$", uses or "")
    if not match:
        return None
    path = os.path.join(match.group(1), "action.yml")
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as file:
        return yaml.safe_load(file)


def row_keys():
    """The keys a row may carry, each an output of tool/ci/resolve_row.sh."""
    try:
        with open("tool/row_keys.txt", encoding="utf-8") as file:
            text = file.read()
    except OSError:
        return None
    read = text.split("\n# Read keys", 1)[-1]
    return {line.split()[0].lstrip("+") for line in read.split("\n") if line.strip() and not line.startswith("#")}


def reference_faults(where, steps, text):
    """A steps.<id>.outputs.<name> of [text] that names nothing declared."""
    by_id = {s["id"]: s for s in steps if "id" in s}
    faults = []
    for step_id, name in sorted(set(re.findall(r"\bsteps\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)", text))):
        step = by_id.get(step_id)
        if step is None:
            faults.append(f"{where}reads steps.{step_id}.outputs.{name}, and no step has the id {step_id}")
            continue
        action = used_action(step.get("uses"))
        if action is not None:
            if name not in (action.get("outputs") or {}):
                faults.append(f"{where}reads steps.{step_id}.outputs.{name}, which {step['uses']} does not declare")
        elif "resolve_row.sh" in step.get("run", ""):
            keys = row_keys()
            if keys is not None and name not in keys:
                faults.append(f"{where}reads steps.{step_id}.outputs.{name}, and {name} is no key of a row")
    return faults


def faults_of(path, document):
    if not isinstance(document, dict):
        return []
    faults = []
    if path.endswith("action.yml"):
        if (document.get("runs") or {}).get("using") == "composite":
            faults += composite_faults(document)
        steps = (document.get("runs") or {}).get("steps") or []
        faults += reference_faults("", steps, yaml.safe_dump(without_descriptions(document)))
    for job_id, job in (document.get("jobs") or {}).items():
        faults += reference_faults(f"job {job_id} ", job.get("steps") or [], yaml.safe_dump(job))
    return faults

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
    for fault in faults_of(path, document):
        bad += 1
        print(f"::error file={path}::{path}: {fault}", file=sys.stderr)
    if not path.endswith("action.yml"):
        continue
    code = re.sub(r"(?m)^\s*#.*$", "", text)
    for name in sorted(set(re.findall(r"\binputs\.([A-Za-z0-9_-]+)", code)) - set(document.get("inputs") or {})):
        bad += 1
        print(f"::error file={path}::{path}: reads inputs.{name}, which it does not declare", file=sys.stderr)
if bad:
    sys.exit(1)
print(f"YAML parse: OK ({len(sys.argv) - 1} files)")
