#!/usr/bin/env python3
"""Compile docs/verify/aevum_escrow_standard_input.json and compare with the code on chain 44005.

Usage: python3 docs/verify/check_bytecode.py /path/to/solc-0.8.24
Reports three results: exact runtime match, match with the immutable slot masked, and the metadata tail.
"""
import json, subprocess, sys, urllib.request
from pathlib import Path

HERE = Path(__file__).parent
ESCROW = "0xFF26781D65a8D7589699B6bcd4Cb137Bf67A7d64"
CREATE_TX = "0x456d4103e6c983dbcb3519dbd363428345fc0d8da48b3ca93fb135284eee461a"
RPC = "https://rpc-test.qday.info"


def rpc(method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(RPC, body, {"content-type": "application/json", "User-Agent": "curl/8.5.0"})
    return json.load(urllib.request.urlopen(req, timeout=60))["result"]


std = json.loads((HERE / "aevum_escrow_standard_input.json").read_text())
std["settings"]["outputSelection"] = {"*": {"*": ["evm.bytecode.object", "evm.deployedBytecode.object",
                                                  "evm.deployedBytecode.immutableReferences"]}}
out = json.loads(subprocess.run([sys.argv[1], "--standard-json"], input=json.dumps(std),
                                capture_output=True, text=True, check=True).stdout)
evm = out["contracts"]["src/AevumAgentEscrow.sol"]["AevumAgentEscrow"]["evm"]
local = evm["deployedBytecode"]["object"]
chain = rpc("eth_getCode", [ESCROW, "latest"])[2:]
tx_input = rpc("eth_getTransactionByHash", [CREATE_TX])["input"][2:]

masked = list(local)
for refs in evm["deployedBytecode"]["immutableReferences"].values():
    for r in refs:
        for i in range(r["start"] * 2, (r["start"] + r["length"]) * 2):
            masked[i] = chain[i]
masked = "".join(masked)
tail = int(chain[-4:], 16) * 2 + 4
print("runtime exact match:           ", chain == local)
print("runtime match, immutable masked:", chain == masked)
print("runtime match, immutable and metadata tail masked:", chain[:-tail] == masked[:-tail])
print("chain metadata tail:", chain[-tail:])
print("local metadata tail:", local[-tail:])
creation = evm["bytecode"]["object"]
print("constructor args on chain:", tx_input[len(creation):])
