"""
Bridge the simulator's loopback tether to the host test runner.
"""

from contextlib import ExitStack
import errno
import select
import socket


def relay(watch: socket.socket, runner: socket.socket) -> None:
    runner.sendall(b"\x01")
    peers = {watch: runner, runner: watch}
    while True:
        readable, _, _ = select.select(list(peers), [], [])
        for source in readable:
            data = source.recv(16384)
            if not data:
                return
            peers[source].sendall(data)


def main() -> None:
    with ExitStack() as sockets:
        listeners = [sockets.enter_context(socket.create_server(("127.0.0.1", 7381)))]
        # The simulator can resolve localhost to either loopback address family.
        if socket.has_ipv6:
            try:
                ipv6 = socket.create_server(("::1", 7381), family=socket.AF_INET6)
            except OSError as error:
                if error.errno not in (errno.EAFNOSUPPORT, errno.EADDRNOTAVAIL, errno.EPROTONOSUPPORT):
                    raise
            else:
                listeners.append(sockets.enter_context(ipv6))
        print("Listening for Garmin tether", flush=True)
        while True:
            ready, _, _ = select.select(listeners, [], [])
            watch, _ = ready[0].accept()
            with watch, socket.create_server(("0.0.0.0", 17382)) as host:
                host.settimeout(10)
                try:
                    runner, _ = host.accept()
                    with runner:
                        relay(watch, runner)
                except ConnectionError:
                    continue
                except TimeoutError:
                    continue


if __name__ == "__main__":
    main()
