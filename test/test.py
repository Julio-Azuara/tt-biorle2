"""BioRLE-2 tests for the Tiny Tapeout layout (RTL and gate level).

Drives tb.v through the TT pins: ADS1292R SPI frames in, UART out, compared
bit-exactly with biorle2_model.py and decoded back to the input. Settling uses
Timer(2 ns) after each clock edge so the same test works on the unit-delay
gate-level netlist (GATES=yes) and on RTL. Kept short for gate-level speed.
"""
import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

HERE = Path(__file__).resolve().parent
for p in (HERE, HERE.parents[1] / "tb"):          # CI copy, or the private repo tree
    if (p / "biorle2_model.py").exists():
        sys.path.insert(0, str(p))
        break
from biorle2_model import Biorle2Model, decode  # noqa: E402

BAUD = 27
SCK_HALF = 3


def frame72(ch1, ch2=0, status=0xC00000):
    return ((status & 0xFFFFFF) << 48) | (((ch1 & 0xFFFF) << 8) << 24) | ((ch2 & 0xFFFF) << 8)


class Pins:
    def __init__(self, dut):
        self.dut, self.v = dut, 0b0000_0100

    def set(self, bit, val):
        self.v = (self.v | (1 << bit)) if val else (self.v & ~(1 << bit))
        self.dut.ui_in.value = self.v


async def cycles(dut, n):
    for _ in range(n):
        await RisingEdge(dut.clk)


async def settle(dut):
    await RisingEdge(dut.clk)
    await Timer(2, unit="ns")


async def uart_monitor(dut, sink):
    while True:
        await settle(dut)
        if int(dut.uo_out.value) & 1:
            continue
        await cycles(dut, BAUD // 2)
        await Timer(2, unit="ns")
        if int(dut.uo_out.value) & 1:
            continue
        val = 0
        for bit in range(8):
            await cycles(dut, BAUD)
            await Timer(2, unit="ns")
            val |= (int(dut.uo_out.value) & 1) << bit
        await cycles(dut, BAUD)
        await Timer(2, unit="ns")
        assert int(dut.uo_out.value) & 1, "UART framing error"
        sink.append(val)


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    pins = Pins(dut)
    dut.ui_in.value = pins.v
    dut.uio_in.value = 0
    dut.ena.value = 1
    dut.rst_n.value = 0
    await cycles(dut, 10)
    dut.rst_n.value = 1
    await cycles(dut, 5)
    rx = []
    cocotb.start_soon(uart_monitor(dut, rx))
    return pins, rx


async def send_sample(dut, pins, ch1, ch2=0, period=1200):
    f = frame72(ch1, ch2)
    pins.set(2, 0)
    await cycles(dut, 2)
    for i in range(72):
        pins.set(0, (f >> (71 - i)) & 1)
        pins.set(1, 1)
        await cycles(dut, SCK_HALF)
        pins.set(1, 0)
        await cycles(dut, SCK_HALF)
    await cycles(dut, 2)
    pins.set(2, 1)
    await cycles(dut, max(4, period - (72 * 2 * SCK_HALF + 4)))


async def pulse(dut, pins, bit):
    pins.set(bit, 1)
    await cycles(dut, 6)
    pins.set(bit, 0)
    await cycles(dut, 6)


async def drain(dut, quiet=600):
    idle = 0
    while idle < quiet:
        await settle(dut)
        idle = 0 if (int(dut.uo_out.value) >> 1) & 1 else idle + 1


def check(rx, m, xs=None):
    exp = m.stream()
    assert rx == exp, f"stream mismatch: got {len(rx)} bytes, exp {len(exp)}"
    if xs is not None:
        assert decode(bytes(rx), len(xs)) == xs, "decoder did not reconstruct the input"


def ecg_like(n, seed=3):
    rnd, x, out = random.Random(seed), 120, []
    for i in range(n):
        x += rnd.choice([-3, -2, -1, 0, 0, 1, 2, 3])
        if i % 40 == 20:
            x += 700                   # QRS-like jump: escape code
        if i % 40 == 24:
            x -= 700
        out.append(x)
    return out


@cocotb.test()
async def test_ecg_stream_bit_exact(dut):
    """ECG-like stream with escapes: bit-exact, exact reconstruction, no flags."""
    pins, rx = await start(dut)
    xs, m = ecg_like(80), Biorle2Model()
    for x in xs:
        m.sample(x)
        await send_sample(dut, pins, x)
    m.flush()
    await pulse(dut, pins, 4)
    await drain(dut)
    check(rx, m, xs)
    assert int(dut.uio_out.value) & 0b11 == 0, "overrun or sample_drop flagged"
    assert int(dut.uio_oe.value) == 0b0000_0011


@cocotb.test()
async def test_ch2_bypass_and_flush(dut):
    """CH2 capture, bypass in the middle of a block, then coding resumes."""
    pins, rx = await start(dut)
    pins.set(6, 1)
    await cycles(dut, 6)
    m = Biorle2Model()
    seq = [(v, 0) for v in (5, 9, -4, -30000, 31000)] + [(-2, 1), (513, 1)] + \
          [(v, 0) for v in (7, 8, 8, 9)]
    cur = 0
    for x, b in seq:
        if b != cur:
            pins.set(3, b)
            await cycles(dut, 6)
            cur = b
        m.sample(x, bypass=bool(b))
        await send_sample(dut, pins, 0x1234, x)
    m.flush()
    await pulse(dut, pins, 4)
    await drain(dut)
    check(rx, m)


@cocotb.test()
async def test_short_frame_flagged(dut):
    """A 30-bit SPI frame raises spi_error (uo[3]) and emits nothing."""
    pins, rx = await start(dut)
    f = frame72(1234)
    pins.set(2, 0)
    await cycles(dut, 2)
    for i in range(30):
        pins.set(0, (f >> (71 - i)) & 1)
        pins.set(1, 1)
        await cycles(dut, SCK_HALF)
        pins.set(1, 0)
        await cycles(dut, SCK_HALF)
    pins.set(2, 1)
    await cycles(dut, 10)
    await Timer(2, unit="ns")
    assert (int(dut.uo_out.value) >> 3) & 1 == 1
    await drain(dut, quiet=300)
    assert rx == []
