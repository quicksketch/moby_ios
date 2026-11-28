#!/usr/bin/env python3
"""
Forwards a port on this computer's Wi-Fi address to the DDEV router, so an
iPhone on the same network can reach a local site while testing. Stop it with
Ctrl+C when done.

    tools/lan-proxy.py 192.168.1.189 8080 [ROUTER_PORT]

ROUTER_PORT is DDEV's router HTTP port, 80 by default. `ddev describe` shows
it in the site's http:// URL, such as 30002.

The site also needs a hostname that resolves to that address, such as
quicksketch.192-168-1-189.nip.io, added to DDEV's additional_fqdns.
"""
import asyncio
import sys

LISTEN_HOST = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
LISTEN_PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8080
ROUTER_PORT = int(sys.argv[3]) if len(sys.argv) > 3 else 80


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except (ConnectionError, OSError):
        pass
    finally:
        writer.close()


async def handle(client_reader, client_writer):
    try:
        reader, writer = await asyncio.open_connection("127.0.0.1", ROUTER_PORT)
    except OSError:
        client_writer.close()
        return
    await asyncio.gather(pipe(client_reader, writer), pipe(reader, client_writer))


async def main():
    server = await asyncio.start_server(handle, LISTEN_HOST, LISTEN_PORT)
    print(f"Forwarding {LISTEN_HOST}:{LISTEN_PORT} to the DDEV router", flush=True)
    async with server:
        await server.serve_forever()


asyncio.run(main())
