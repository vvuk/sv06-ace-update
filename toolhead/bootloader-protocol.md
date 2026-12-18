# SV06 ACE toolhead bootloader protocol

The toolhead's STM32F103 runs Sovol/Makerbase's own USB serial bootloader. The protocol below was reverse-engineered from `/root/hid-flash`, a Makerbase-modified HID-Flash v2.4.2c that talks over CDC serial instead of HID. Use it if you want a flasher that doesn't need Sovol's aarch64 binary.

- **USB:** `0483:5740`, "STMicroelectronics STM32 Virtual ComPort", CDC ACM. It is present for about 9 s after every reset, then the bootloader jumps to the app at `0x08005000`. The bootloader takes 20 KiB.
- **Frame:** `A5 type lenH lenL data[len] crcH crcL`.
  - CRC-16/USB (poly 0x8005 reflected, init 0xFFFF, final xor 0xFFFF), computed over `type` through the end of `data`.
  - Multi-byte fields are big-endian.

| Step | type | data | Expected reply |
|---|---|---|---|
| hello | 0 | `01 00` | hid-flash accepts any reply longer than 1 byte |
| start | 1 | `01 00` + file size (u32) | any |
| data block | 2 | seq (u32, from 0) + length (u16) + up to 1024 bytes | type 2; `data[6]` is 1 for OK, 2 for resend |
| end | 1 | `02 01` | type 1, `data[0]` = 2 |
| abort | 1 | `02 02` | type 1, `data[0]` = 2 |

hid-flash waits up to 5 s for each reply and resends a data block once on timeout. The bootloader resets into the app right after `end`, so the last read can fail with EIO even when the flash worked.
