"""HEM-7600T BLE peripheral emulator for Windows/Linux using `bless`.

Advertises 'BLESmart_HEM7600T-EMU' with service 0x1810, characteristic 0x2A35 (indicate) and
0x2A49 (read, 0x27 0x00). It sends a normal-range reading (flags 0x1E)
every --interval seconds (only subscribed centrals receive the indication), --count
times, then (optionally) stops so the app sees disconnect/rescan.

  pip install -r requirements-dev.txt
  python omron_emulator.py --count 3 --interval 5

NOTE: Windows needs a Bluetooth adapter that supports the peripheral (GATT server) role, and the
app (bleak) usually cannot discover a peripheral hosted on the SAME adapter. See README.md.
"""
import argparse, asyncio, logging, random, struct, sys
from datetime import datetime

NAME = 'BLESmart_HEM7600T-EMU'
BPS = '00001810-0000-1000-8000-00805f9b34fb'
BPM = '00002a35-0000-1000-8000-00805f9b34fb'
BPF = '00002a49-0000-1000-8000-00805f9b34fb'
FEATURE = bytes([0x27, 0x00])

def encode_reading(sys_=None, dia=None, pulse=None, when=None, user_id=1, status=0):
    """Flags 0x1E: timestamp + pulse + user ID + status, mmHg, SFLOAT exponent 0."""
    sys_ = sys_ if sys_ is not None else random.randint(108, 118)
    dia = dia if dia is not None else random.randint(68, 78)
    pulse = pulse if pulse is not None else random.randint(62, 76)
    mp = round(dia + (sys_ - dia) / 3)
    when = when or datetime.now()
    sf = lambda v: v & 0x0FFF
    return (bytes([0x1E]) + struct.pack('<HHH', sf(sys_), sf(dia), sf(mp)) +
            struct.pack('<HBBBBB', when.year, when.month, when.day, when.hour, when.minute, when.second) +
            struct.pack('<H', sf(pulse)) + bytes([user_id]) + struct.pack('<H', status))

async def run(count, interval, stop_after):
    from bless import (BlessServer, GATTCharacteristicProperties as P, GATTAttributePermissions as A)
    log = logging.getLogger('emu')
    subscribed = asyncio.Event()
    server = BlessServer(name=NAME, loop=asyncio.get_running_loop())
    server.read_request_func = lambda ch, **kw: ch.value
    server.write_request_func = lambda ch, value, **kw: setattr(ch, 'value', value)
    await server.add_new_service(BPS)
    await server.add_new_characteristic(BPS, BPM, P.indicate, None, A.readable)
    await server.add_new_characteristic(BPS, BPF, P.read, FEATURE, A.readable)
    await server.start()
    log.info('advertising %s (service 0x1810)', NAME)
    print('ADVERTISING', NAME, flush=True)
    sent = 0
    try:
        while count == 0 or sent < count:
            await asyncio.sleep(interval)
            data = encode_reading()
            server.get_characteristic(BPM).value = data
            ok = server.update_value(BPS, BPM)
            sent += 1
            print('SENT %d %s (update_value=%s)' % (sent, data.hex(), ok), flush=True)
        if not stop_after:
            await asyncio.Event().wait()
    finally:
        await server.stop()
        print('STOPPED', flush=True)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--count', type=int, default=3, help='readings to send (0 = forever)')
    ap.add_argument('--interval', type=float, default=5.0)
    ap.add_argument('--keep-running', action='store_true', help='do not stop after --count')
    ap.add_argument('--dump', type=int, default=0, help='mock mode: print N payload hex lines (no BLE) and exit')
    ap.add_argument('--seed', type=int, default=7600, help='random seed for --dump')
    a = ap.parse_args()
    if a.dump:
        # Mock/dump mode: deterministic indication payloads for unit tests (C# xUnit etc.); no bless/BLE needed.
        random.seed(a.seed)
        for k in range(a.dump):
            print(encode_reading(when=datetime(2026, 11, 1 + k // 3, 7 + (k % 3) * 6, 30, 0)).hex())
        return
    logging.basicConfig(level=logging.INFO)
    asyncio.run(run(a.count, a.interval, not a.keep_running))

if __name__ == '__main__':
    main()
