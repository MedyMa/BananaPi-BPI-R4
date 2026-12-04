#!/usr/bin/env python3
"""Run the prepared R4 driver's PPPoE and VLAN decisions with modeled MMIO."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile


def function(source, name):
    signature = rf"^(?:static )?(?:inline )?(?:bool|void|u64|int)\s+{name}\("
    match = re.search(signature, source, re.MULTILINE)
    if not match:
        raise ValueError(f"Missing function {name}")
    end = source.index("\n}", match.end()) + 2
    return source[match.start():end]


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("kernel", type=Path, help="prepared kernel source directory")
args = parser.parse_args()
kernel = args.kernel
hnat = kernel / "drivers/net/ethernet/mediatek/mtk_hnat"
sources = [
    (kernel / "include/net/hnat_pppoe.h", ["hnat_pppoe_active", "hnat_pppoe_cookie"]),
    (kernel / "net/netfilter/nf_hnat_pppoe.c", ["hnat_pppoe_new_cookie"]),
    (kernel / "drivers/net/ppp/ppp_generic.c", ["ppp_update_offload_session"]),
    (hnat / "hnat_account.c", [
        "pppoe_dev_current", "pppoe_owner_current", "pppoe_can_publish",
        "vif_accountable", "owner_update_vifs", "account_clear_locked", "pppoe_retire_slot",
    ]),
    (hnat / "hnat_nf_hook.c", ["hnat_append_vlan", "hnat_fill_vlans", "hnat_bridge_egress"]),
    (kernel / "net/bridge/br_device.c", ["br_flow_offload_check"]),
]
with tempfile.TemporaryDirectory() as tmp:
    build = Path(tmp)
    code = []
    for path, names in sources:
        contents = path.read_text()
        code.extend(function(contents, name) for name in names)
    (build / "production.h").write_text("\n\n".join(code) + "\n")
    fixture = Path(__file__).with_name("fixture.c")
    binary = build / "test"
    subprocess.run([os.environ.get("HOSTCC", "cc"), "-std=gnu11", "-Wall", "-Wextra",
                    "-Werror", "-fsanitize=undefined", "-I", tmp, str(fixture),
                    "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
