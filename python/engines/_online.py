"""Whether a service can be reached at all, told in a few seconds: the cloud
engines (cloud.py, cloud_stt.py) ask before starting, and when a request
fails to connect. With the network down, a request waited on its own timeouts
and the system's name lookup, which doesn't keep to them: starting a cloud
translator sat at 99% for a minute, then said a sentence was left out. Not an
engine itself: the leading "_" keeps it out of worker.py's list.
"""

import socket
import threading
import urllib.parse

# Seconds the whole check may take: looking the name up, then connecting.
WAIT = 3.0


def offline(why):
    """What the user is told when the service can't be reached."""
    return f"No internet connection: {why}. Check the network, then start it again"


def host(url):
    """The host and port of `url` (https:// or wss://, or a bare host)."""
    parts = urllib.parse.urlsplit(url if "//" in url else f"https://{url}")
    secure = parts.scheme in ("https", "wss")
    return parts.hostname or url, parts.port or (443 if secure else 80)


def reachable(url, wait=WAIT):
    """Whether `url`'s host answers within `wait` seconds. The lookup runs on
    a thread of its own: getaddrinfo has no timeout."""
    name, port = host(url)
    result = []

    def look():
        try:
            result.append(socket.getaddrinfo(name, port, type=socket.SOCK_STREAM))
        except OSError:
            result.append(None)

    worker = threading.Thread(target=look, daemon=True)
    worker.start()
    worker.join(wait)
    found = result[0] if result else None
    if not found:
        return False
    family, kind, protocol, _, address = found[0]
    try:
        with socket.socket(family, kind, protocol) as connection:
            connection.settimeout(max(0.5, wait / 2))
            connection.connect(address)
        return True
    except OSError:
        return False
