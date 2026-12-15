#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Write an ath10k board-2.bin (board data API 2) from board files.

Usage: ath10k-board2.py OUT NAME FILE [NAME FILE ...]

Each NAME is the board name ath10k looks up, e.g.
"bus=snoc,qmi-board-id=ff,qmi-chip-id=120,variant=Motorola_doha"
(drivers/net/wireless/ath/ath10k/core.c, ath10k_core_create_board_name).
Same layout as qca-swiss-army-knife's ath10k-bdencoder: the magic
"QCA-ATH10K-BOARD\\0" padded to 4 bytes, then one BOARD IE (id 0) per
entry holding a NAME IE (id 0) and a DATA IE (id 1). Every IE is
<le32 id><le32 len><data>, its data padded to 4 bytes.
Forgejo #151, docs/mainline/WIFI.md.
"""
import struct
import sys

MAGIC = b"QCA-ATH10K-BOARD\0"
IE_BOARD, IE_BOARD_NAME, IE_BOARD_DATA = 0, 0, 1


def pad4(b):
    return b + b"\0" * (-len(b) % 4)


def ie(ie_id, data):
    return struct.pack("<II", ie_id, len(data)) + pad4(data)


def main(argv):
    if len(argv) < 4 or len(argv) % 2:
        sys.exit("usage: ath10k-board2.py OUT NAME FILE [NAME FILE ...]")
    out = pad4(MAGIC)
    for name, path in zip(argv[2::2], argv[3::2]):
        with open(path, "rb") as f:
            data = f.read()
        if not data:
            sys.exit(f"ath10k-board2: {path} is empty")
        out += ie(IE_BOARD, ie(IE_BOARD_NAME, name.encode()) + ie(IE_BOARD_DATA, data))
    with open(argv[1], "wb") as f:
        f.write(out)


if __name__ == "__main__":
    main(sys.argv)
