"""Taking a copy of an mlx-lm conversation cache, to go back to it: Qwen4's
can't be trimmed (its linear attention keeps a running state). The copy
walks the cache objects' attributes, lists and tuples included (a CacheList
keeps its KV caches in a tuple), and copies their arrays: a layer writes into
its buffers in place, before its position too. Not an engine itself: the
leading "_" keeps it out of worker.py's list.
"""


class _Object:
    def __init__(self, target, attributes):
        self.target = target
        self.attributes = attributes


def take(value):
    """A copy of `value`, to `put` back."""
    import mlx.core as mx

    copy = _copy(value)
    mx.eval(_arrays(copy, []))
    return copy


def put(copy):
    """Puts back what `take` copied; the copy can be put back again."""
    _put(copy)


def _copy(value):
    import mlx.core as mx

    if isinstance(value, (list, tuple)):
        return type(value)(_copy(item) for item in value)
    if isinstance(value, mx.array):
        return mx.array(value)
    if hasattr(value, "__dict__"):
        return _Object(value, {name: _copy(item) for name, item in value.__dict__.items()})
    return value


def _put(value):
    import mlx.core as mx

    if isinstance(value, (list, tuple)):
        return type(value)(_put(item) for item in value)
    if isinstance(value, _Object):
        value.target.__dict__.clear()
        value.target.__dict__.update({name: _put(item) for name, item in value.attributes.items()})
        return value.target
    if isinstance(value, mx.array):
        # A copy again: what is put back is written into in place.
        return mx.array(value)
    return value


def _arrays(value, found):
    import mlx.core as mx

    if isinstance(value, (list, tuple)):
        for item in value:
            _arrays(item, found)
    elif isinstance(value, _Object):
        for item in value.attributes.values():
            _arrays(item, found)
    elif isinstance(value, mx.array):
        found.append(value)
    return found
