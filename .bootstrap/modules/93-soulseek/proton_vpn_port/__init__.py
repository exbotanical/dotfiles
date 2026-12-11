"""Sets the listening port to the port that the Proton VPN app forwards.

The Proton VPN app writes the forwarded port to a file in its runtime folder each time
the local agent reports the connection as connected, which includes a change of port,
and empties the file when the connection ends. The plugin reads the file every few
seconds. When the file contains a port, the plugin stores it as the listening port and
reconnects to the server if the current session listens on another port, as the
Preferences dialog does after a change of port.
"""

import os
from pathlib import Path
from typing import override

from pynicotine.events import events
from pynicotine.pluginsystem import BasePlugin
from pynicotine.slskmessages import UserStatus

POLL_SECONDS = 5
MAX_PORT = 65535


def forwarded_port_file() -> Path:
    """Return the port file that the Proton VPN app writes in the runtime folder."""
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    return Path(runtime_dir, "Proton", "VPN", "forwarded_port")


def read_port(path: Path) -> int | None:
    """Return the port in the file, or None when it is missing, empty, or invalid."""
    try:
        port = int(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return port if 0 < port <= MAX_PORT else None


class Plugin(BasePlugin):
    def __init__(self) -> None:
        super().__init__()
        self.port_file: Path = forwarded_port_file()
        self.event_id: int | None = None

    @override
    def init(self) -> None:
        if self.core.cli_listen_port is not None:
            self.log(
                "Makes no change, since --port %d replaces the stored port",
                (self.core.cli_listen_port,),
            )
            return

        # At startup Nicotine+ loads plugins before it connects to the server, so the
        # first connection already uses the forwarded port.
        self.apply_forwarded_port()
        self.event_id = events.schedule(
            delay=POLL_SECONDS, callback=self.apply_forwarded_port, repeat=True
        )

    @override
    def disable(self) -> None:
        if self.event_id is not None:
            events.cancel_scheduled(self.event_id)
            self.event_id = None

    def apply_forwarded_port(self) -> None:
        port = read_port(self.port_file)
        if port is None:
            return

        server = self.config.sections["server"]
        if server["portrange"] != (port, port):
            server["portrange"] = (port, port)
            self.config.write_configuration()
            self.log("Listening port set to %d, the port Proton VPN forwards", (port,))

        users = self.core.users
        if users.login_status != UserStatus.OFFLINE and users.public_port != port:
            self.core.reconnect()
