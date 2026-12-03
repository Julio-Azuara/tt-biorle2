"""BioRLE-2 bit-exact chip model (reference for the RTL and the host decoder).

Stream format (one sample at a time, bits packed LSB-first into bytes):

  Coded sample, with k taken from the adaptive state before the update:
    1. u = zigzag(x - prev), 17 bits.
    2. Remainder: the k low bits of u, LSB first.
    3. Quotient q = u >> k in unary: q ones then a zero. If q >= 16 (escape):
       16 ones, a zero, then q as 17 raw bits, LSB first.
    4. Update: A += u, N += 1; when N reaches 16, A >>= 1 and N = 8.
       k for the next sample = smallest k <= 15 with (N << k) >= A.

  Blocks: the coder state (prev = 0, A = 4, N = 1, k = 2) resets after 512
  coded samples or on a flush request; the stream is then padded with zero
  bits to a byte boundary. A flush with an empty block does nothing.

  Bypass samples: the open block (if any) is closed first, then the sample is
  sent as 16 raw bits LSB first (two bytes, little-endian). Bypass samples do
  not touch the coder state or the block counter.

Differences from the study codec (biorle2_study/rice_codec.py): the remainder
is sent before the unary quotient, and an escape carries q (not u) in 17 raw
bits after the remainder. Both let the hardware emit bits during a single
right shift of u, with no barrel shifter. Non-escape code lengths are equal.
"""
from __future__ import annotations

QMAX = 16
RAW_BITS = 17
N_RESET = 16
A_INIT = 4
K_INIT = 2           # choose_k(A_INIT, 1)
BLOCK = 512
A_BITS = 21          # hardware accumulator width (proven sufficient below)


def zigzag(e: int) -> int:
    return 2 * e if e >= 0 else -2 * e - 1


def unzigzag(u: int) -> int:
    return u >> 1 if not u & 1 else -((u + 1) >> 1)


def choose_k(a: int, n: int) -> int:
    k = 0
    while (n << k) < a and k < 15:
        k += 1
    return k


def s16(v: int) -> int:
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


class Biorle2Model:
    """Event-driven model: call sample() and flush() in chip order."""

    def __init__(self):
        self.tokens: list = []       # 0/1 bits and "A" (align) markers
        self.max_a = 0
        self._reset_coder()
        self.blk = 0

    def _reset_coder(self):
        self.prev, self.a, self.n, self.k = 0, A_INIT, 1, K_INIT

    def _bits(self, v: int, n: int):
        self.tokens.extend((v >> i) & 1 for i in range(n))

    def _close_block(self):
        self.tokens.append("A")
        self._reset_coder()
        self.blk = 0

    def sample(self, x: int, bypass: bool = False):
        x = s16(x)
        if bypass:
            if self.blk:
                self._close_block()
            self._bits(x & 0xFFFF, 16)
            return
        u = zigzag(x - self.prev)
        self.prev = x
        k = self.k
        self._bits(u, k)
        q = u >> k
        if q >= QMAX:
            self.tokens.extend([1] * QMAX + [0])
            self._bits(q, RAW_BITS)
        else:
            self.tokens.extend([1] * q + [0])
        self.a += u
        self.n += 1
        if self.n >= N_RESET:
            self.a, self.n = self.a >> 1, self.n >> 1
        self.max_a = max(self.max_a, self.a)
        assert self.a < (1 << A_BITS)
        self.k = choose_k(self.a, self.n)
        self.blk += 1
        if self.blk == BLOCK:
            self._close_block()

    def flush(self):
        if self.blk:
            self._close_block()

    def bits(self) -> list:
        """Token stream as the encoder emits it (bits and 'A' markers)."""
        return list(self.tokens)

    def stream(self) -> list[int]:
        """Bytes as they leave the UART (the partial last byte is not sent)."""
        out, acc, nb = [], 0, 0
        for t in self.tokens:
            if t == "A":
                if nb:
                    out.append(acc)
                acc, nb = 0, 0
                continue
            acc |= t << nb
            nb += 1
            if nb == 8:
                out.append(acc)
                acc, nb = 0, 0
        return out


def encode(samples, flush_at_end: bool = True) -> list[int]:
    m = Biorle2Model()
    for x in samples:
        m.sample(x)
    if flush_at_end:
        m.flush()
    return m.stream()


def decode(data, count: int) -> list[int]:
    """Host decoder for a compressed (non-bypass) stream of `count` samples."""
    pos = 0

    def bit():
        nonlocal pos
        b = (data[pos >> 3] >> (pos & 7)) & 1
        pos += 1
        return b

    def bits(n):
        return sum(bit() << i for i in range(n))

    out = []
    while len(out) < count:
        prev, a, n, k = 0, A_INIT, 1, K_INIT
        for _ in range(min(BLOCK, count - len(out))):
            r = bits(k)
            q = 0
            while bit():
                q += 1
            if q >= QMAX:
                q = bits(RAW_BITS)
            u = (q << k) | r
            prev = s16(prev + unzigzag(u))
            out.append(prev)
            a += u
            n += 1
            if n >= N_RESET:
                a, n = a >> 1, n >> 1
            k = choose_k(a, n)
        pos = (pos + 7) & ~7
    return out


if __name__ == "__main__":
    import random
    rnd = random.Random(1)
    for trial in range(3):
        xs = [rnd.randint(-32768, 32767) for _ in range(3000)]
        assert decode(encode(xs), len(xs)) == xs
    m = Biorle2Model()
    for x in [32767, -32768] * 4000:          # largest possible residuals
        m.sample(x)
    print("max A seen:", m.max_a, "limit:", 1 << A_BITS)
    print("self-test ok")
