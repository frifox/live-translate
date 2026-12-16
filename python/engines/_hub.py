"""Weights as the app names them: a Hugging Face repository, then "@" and
a revision and "#" and file patterns, comma-separated, when the package
pins them ("owner/name@abc123#*-Q8_0-*.gguf"). Not an engine itself: the
leading "_" keeps it out of worker.py's list.
"""


def parse(locator):
    """(repository, revision or None, patterns or None)."""
    rest, _, files = locator.partition("#")
    repository, _, revision = rest.partition("@")
    return repository, revision or None, [f for f in files.split(",") if f] or None


def files(locator):
    """The local paths of the weights' files, from the cache, sorted (a
    split GGUF's first part first); offline. Not "._name": macOS keeps a
    file's attributes in one beside it on an exFAT disk."""
    import fnmatch
    import os
    from huggingface_hub import snapshot_download

    repository, revision, patterns = parse(locator)
    folder = snapshot_download(repository, revision=revision, allow_patterns=patterns, local_files_only=True)
    found = []
    for root, _, names in os.walk(folder):
        for name in names:
            path = os.path.relpath(os.path.join(root, name), folder)
            if name.startswith("._"):
                continue
            if patterns is None or any(fnmatch.fnmatch(path, p) for p in patterns):
                found.append(os.path.join(folder, path))
    return sorted(found)
