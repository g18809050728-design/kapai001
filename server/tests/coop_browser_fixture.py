"""Launch the real gateway with only its match allocation fixed for replay."""
import os
import sys

import uvicorn

assert os.environ["KAPAI_DB_NAME"] == "kapai_coop_verify"
assert os.environ["KAPAI_ORIGIN"] == "https://127.0.0.1:18546"

from kapai import coop_store

match_ids = iter(sys.argv[3:])
production_allocate_match = coop_store.allocate_match


def fixture_allocation():
    return {**production_allocate_match(), "seed": "42", "match_id": next(match_ids)}


coop_store.allocate_match = fixture_allocation
# Keep first account/lobby operations separate from local Godot cold startup.
for worker in coop_store.workers:
    info = worker.call({"op": "info"})
    assert info["protocol_version"] == 1
uvicorn.run("kapai.main:api", host="127.0.0.1", port=18546, access_log=False,
            ssl_certfile=sys.argv[1], ssl_keyfile=sys.argv[2],
            proxy_headers=True, forwarded_allow_ips="127.0.0.1")
