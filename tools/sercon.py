#!/usr/bin/env python3
"""Tiny serial helper for the SV06 ACE debug console (1.5 Mbaud on /dev/ttyACM0).
  sercon.py log SECONDS                 - capture output
  sercon.py uboot                       - spam Ctrl+C until the U-Boot prompt appears (reboot the board first)
  sercon.py cmd 'command' [TIMEOUT]     - send a line, print output until prompt/timeout
"""
import sys, time, serial
import os
P = serial.Serial(os.environ.get('SERIAL', '/dev/ttyACM0'), 1500000, timeout=0.05)
def read_for(sec, until=None):
    buf = b''; end = time.time() + sec
    while time.time() < end:
        d = P.read(4096)
        if d:
            buf += d; sys.stdout.write(d.decode('utf-8', 'replace')); sys.stdout.flush()
            if until and until in buf[-200:]:
                break
    return buf
mode = sys.argv[1]
if mode == 'log':
    read_for(float(sys.argv[2]))
elif mode == 'uboot':
    end = time.time() + float(sys.argv[2] if len(sys.argv) > 2 else 120); buf = b''
    while time.time() < end:
        P.write(b'\x03'); d = P.read(4096)
        if d:
            buf += d; sys.stdout.write(d.decode('utf-8', 'replace')); sys.stdout.flush()
            if b'=> ' in buf[-100:] or b'=>' in buf[-10:]:
                print('\n[got U-Boot prompt]'); break
    else:
        print('\n[timeout, no prompt]'); sys.exit(1)
elif mode == 'cmd':
    P.reset_input_buffer(); P.write(sys.argv[2].encode() + b'\r')
    read_for(float(sys.argv[3]) if len(sys.argv) > 3 else 5, until=b'=> ')
