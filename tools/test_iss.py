"""Unit tests for the reference model itself, so a bug in the ISS cannot
hide the same bug in the RTL."""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from randgen import b_type, i_type, j_type, li, r_type, s_type, u_type
from rv32i_iss import ISS


def run(words: list[int], steps: int | None = None) -> ISS:
    iss = ISS(b"".join(w.to_bytes(4, "little") for w in words))
    for _ in range(steps or len(words)):
        iss.step()
    return iss


def test_li_builds_any_constant() -> None:
    for value in (0, 1, 0x7FF, 0x800, 0xFFFFF800, 0x12345678, 0xFFFFFFFF, 0x80000000):
        assert run(li(5, value)).x[5] == value


def test_sub_and_sra() -> None:
    iss = run(li(1, 5) + li(2, 7) + [r_type(0x20, 2, 1, 0, 3, 0x33), r_type(0x20, 2, 3, 5, 4, 0x33)])
    assert iss.x[3] == 0xFFFFFFFE  # 5 - 7
    assert iss.x[4] == 0xFFFFFFFF  # -2 >> 7 (arithmetic)


def test_x0_is_never_written() -> None:
    iss = run([i_type(42, 0, 0, 0, 0x13)])
    assert iss.x[0] == 0


def test_branch_taken_and_not_taken() -> None:
    # beq x0, x0, +8 skips the addi at +4
    iss = run(
        [b_type(8, 0, 0, 0), i_type(1, 0, 0, 5, 0x13), i_type(2, 0, 0, 6, 0x13)],
        steps=2,
    )
    assert iss.x[5] == 0 and iss.x[6] == 2


def test_jal_links_and_jumps() -> None:
    iss = run([j_type(8, 1), 0, i_type(3, 0, 0, 7, 0x13)], steps=2)
    assert iss.x[1] == 4 and iss.x[7] == 3


def test_byte_store_and_signed_load() -> None:
    words = (
        li(1, 0x100) + li(2, 0x80) + [s_type(1, 2, 1, 0), i_type(1, 1, 0, 3, 0x03), i_type(1, 1, 4, 4, 0x03)]
    )
    iss = run(words)
    assert iss.x[3] == 0xFFFFFF80  # lb sign-extends
    assert iss.x[4] == 0x80  # lbu does not
    assert iss.mem[0x101] == 0x80 and iss.mem[0x100] == 0


def test_misaligned_word_load_traps() -> None:
    iss = ISS(b"".join(w.to_bytes(4, "little") for w in [i_type(2, 0, 2, 1, 0x03)]))
    assert iss.step().trap == 4


def test_instret_counts_retired_instructions() -> None:
    iss = run([i_type(0, 0, 0, 0, 0x13)] * 3 + [i_type(0xC02, 0, 2, 5, 0x73)])
    assert iss.x[5] == 3


def test_auipc_uses_its_own_pc() -> None:
    iss = run([i_type(0, 0, 0, 0, 0x13), u_type(1, 5, 0x17)])
    assert iss.x[5] == 4 + 0x1000
