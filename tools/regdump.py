#!/usr/bin/env python3
"""Dump RK3308 registers relevant to SDMMC/SDIO (GRF pins of GPIO4_D, CRU sdmmc clocks, dw_mmc @ff480000).
Run as root on the printer. Needs /dev/mem (CONFIG_DEVMEM, !CONFIG_STRICT_DEVMEM or io regions not claimed)."""
import mmap, os, struct, sys
def rd(base, offs):
    fd = os.open('/dev/mem', os.O_RDONLY | os.O_SYNC)
    m = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ, offset=base)
    out = [(o, struct.unpack_from('<I', m, o)[0]) for o in offs]
    m.close(); os.close(fd); return out
GRF = 0xff000000; CRU = 0xff500000; MMC = 0xff480000
regions = {
  'GRF iomux gpio4': (GRF, range(0x80, 0xa0, 4)),
  'GRF pull gpio4':  (GRF, range(0xe0, 0xf0, 4)),
  'GRF drv gpio4':   (GRF, range(0x140, 0x150, 4)),
  'GRF slew gpio4':  (GRF, range(0x190, 0x1a0, 4)),
  'GRF schmitt gpio4': (GRF, range(0x1d0, 0x1e0, 4)),
  'GRF soc_con/com_iomux': (GRF, [0x300,0x304,0x308,0x30c,0x310,0x314,0x318]),
  'GRF io_vsel':     (GRF, [0x600, 0x608]),
  'CRU clksel39 sdmmc': (CRU, [0x19c]), 'CRU gate8': (CRU, [0x320]),
  'CRU mmc phase con': (CRU, [0x480, 0x484, 0x488, 0x48c, 0x490, 0x494]),
  'dw_mmc':          (MMC, [0x00,0x04,0x08,0x0c,0x10,0x14,0x18,0x1c,0x24,0x38,0x40,0x44,0x48,0x4c,0x58,0x5c,0x60,0x64,0x68,0x6c,0x70,0x74,0x80,0x84,0x88,0x8c,0x100,0x104,0x108,0x110,0x130,0x140]),
}
for name, (base, offs) in regions.items():
    try:
        for o, v in rd(base, list(offs)):
            print(f'{name:24s} {base+o:#010x} {v:#010x}')
    except Exception as e:
        print(f'{name}: {e}')
