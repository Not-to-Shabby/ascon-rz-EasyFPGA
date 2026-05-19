# ASCON Lightweight Crypto Demo on RZ-EasyFPGA

A hardware demonstration of the [ASCON](https://ascon.iaik.tugraz.at/) lightweight cryptographic suite running on the **RZ-EasyFPGA A2.2** board (Altera Cyclone IV EP4CE6E22C8N). Features real-time ASCON-128 authenticated encryption and ASCON-Hash256, displayed via VGA with PS/2 keyboard interaction.

> **Based on** [EasyFPGA-VGA](https://github.com/fsmiamoto/EasyFPGA-VGA) by **Francisco Miamoto** — the original VGA display project and board setup guide that serves as the foundation for this demo.
>
> **ASCON core** by **Robert Primas** ([rprimas.github.io](https://rprimas.github.io)) — the lightweight cryptography engine implementing ASCON-AEAD128 and ASCON-Hash256.

---

## Features

| Feature | Description |
|---|---|
| **ASCON-128 Encryption** | Authenticated encryption with 128-bit key, 128-bit nonce, producing 64-bit ciphertext + 128-bit authentication tag |
| **ASCON-Hash256** | 256-bit cryptographic hash of 8-byte input |
| **PS/2 Keyboard Input** | Type plaintext directly via PS/2 keyboard with full scan code → ASCII conversion |
| **Arcade Attract Mode** | Auto-cycling demo using LFSR-generated pseudo-random input when idle |
| **VGA Display** | 640×480 @ 60Hz output with 8×8 font (2× scaled), 40 columns × 30 rows character grid |
| **Hardware Benchmark** | On-screen cycle counter showing exact clock cycles and milliseconds for each crypto operation |
| **Web Verifier** | Browser-based tool to verify FPGA outputs against a software ASCON reference implementation (encrypt, decrypt, and hash) |

---

## Project Structure

```
├── ascon_demo_complete.sv     # Top-level module: FSM, PS/2, ASCON orchestration
├── ascon_core.sv              # ASCON permutation core (by Robert Primas)
├── asconp.sv                  # ASCON-p round function
├── config.sv                  # ASCON core configuration (UROL, CCW, IV constants)
├── functions.sv               # ASCON helper functions
├── register.sv                # Generic register module
├── ps2_keyboard.v             # PS/2 keyboard receiver with debounce & break code filter
├── vga_display_controller.v   # Character-based VGA renderer with built-in font ROM
├── demo_controller.sv         # Demo controller support
├── VgaController.vhd          # Original VGA timing generator (VHDL)
├── VgaUtils.vhd               # VGA utility package (VHDL)
├── ClockDivider.vhd           # Clock divider (VHDL)
├── Debounce.vhd               # Button debounce (VHDL)
├── font_rom.hex               # Font bitmap data
├── verify/
│   └── index.html             # Web-based ASCON verifier (encrypt, decrypt, hash)
├── EasyFPGA-VGA.qpf           # Quartus project file
├── EasyFPGA-VGA.qsf           # Quartus settings & pin assignments
└── docs/                      # Board documentation and images
```

---

## How It Works

### Demo Flow

```
┌─────────────┐    any key    ┌──────────────┐   E / H   ┌─────────────┐
│   SPLASH    │──────────────▶│    SELECT    │──────────▶│  INPUT (8   │
│   Screen    │   or 5s auto  │  [E]ncrypt   │           │  chars via  │
│             │◀──────────────│  [H]ash      │           │  keyboard)  │
└─────────────┘               └──────────────┘           └──────┬──────┘
                                                                │ 8 chars
                                                                ▼
┌─────────────┐               ┌──────────────┐           ┌─────────────┐
│    DONE     │◀──────────────│   ASCON      │◀──────────│  SEQ_START  │
│  CT + TAG   │    output     │  Processing  │  load key │  Load Mode  │
│  + BENCH    │               │  (Key→Nonce  │  + nonce  │             │
│  any key    │               │   →Msg→Tag)  │           │             │
└─────────────┘               └──────────────┘           └─────────────┘
```

### Modes

- **Interactive Mode**: Press any key at the splash screen to enter interactive mode. Select `[E]` for encryption or `[H]` for hashing, then type 8 characters.
- **Attract Mode**: If no key is pressed, the demo auto-cycles every 5 seconds using LFSR-generated random plaintext, alternating between encrypt and hash modes.

### Hardware Benchmark

The results screen displays processing time in both **clock cycles** and **milliseconds**:
```
TIME: 00842 CLKS (0.01684 MS)
```
At 50 MHz (20 ns/cycle), the ASCON core typically completes in < 0.02 ms for a single 64-bit block.

---

## PS/2 Keyboard

The PS/2 receiver module (`ps2_keyboard.v`) implements a robust keyboard interface:

- **3-stage synchronizer** for metastability protection on async clock/data lines
- **256-count debounce filter** on PS/2 clock to reject noise glitches
- **Frame validation** — checks start bit (0) and stop bit (1) before accepting data
- **1 ms timeout watchdog** — resets receiver if a frame is interrupted mid-transmission
- **Break code filtering** — suppresses `0xF0` (key release) and `0xE0` (extended key) prefixes, outputting only make codes (key press)

Supported keys: `a`–`z`, `0`–`9` (mapped from PS/2 Set 2 scan codes).

---

## Web Verifier

Open `verify/index.html` in any modern browser. Three modes are available:

| Mode | Input | Output |
|---|---|---|
| **Encrypt** | 8-char ASCII plaintext | Ciphertext (64-bit) + Tag (128-bit) |
| **Decrypt** | Ciphertext + Tag (hex from FPGA) | Recovered plaintext (ASCII + hex) + Tag verification (✓/✗) |
| **Hash** | 8-char ASCII plaintext | ASCON-Hash256 digest (256-bit) |

The verifier uses the same hardcoded key and nonce as the FPGA:
- **Key**: `000102030405060708090A0B0C0D0E0F`
- **Nonce**: `DEADBEEFCAFEBABE0102030405060708`

---

## Hardware Requirements

- **Board**: RZ-EasyFPGA A2.2 (Altera Cyclone IV EP4CE6E22C8N)
- **VGA Monitor**: 640×480 capable, connected via the board's VGA header
- **PS/2 Keyboard**: Standard PS/2 keyboard (or USB keyboard with PS/2 adapter)
- **Programmer**: USB Blaster (JTAG)

---

## Build & Flash

### Prerequisites

- [Intel Quartus Prime Lite](https://www.intel.com/content/www/us/en/software/programmable/quartus-prime/download.html) (version 20.1.1 or later)
- USB Blaster drivers installed

### Steps

1. **Open the project**
   ```sh
   git clone <this-repo>
   cd EasyFPGA-VGA
   quartus EasyFPGA-VGA.qpf
   ```

2. **Compile** — Press `Ctrl+L` or click the play icon in the toolbar.

3. **Program** — Open the Programmer tool, select the USB Blaster, and click `Start`.

4. **Connect peripherals** — Plug in a VGA monitor and PS/2 keyboard.

---

## ASCON Configuration

The ASCON core is configured in `config.sv`:

| Parameter | Value | Description |
|---|---|---|
| `UROL` | 1 | 1 round of ASCON-p per clock cycle |
| `CCW` | 32 | 32-bit data bus width |
| `IV_AEAD` | `0x00001000808c0001` | ASCON-AEAD128 initialization vector |
| `IV_HASH` | `0x0000080100cc0002` | ASCON-Hash256 initialization vector |

---

## Credits

| Component | Author | License |
|---|---|---|
| **EasyFPGA-VGA** (base project, VGA driver, board guide) | [Francisco Miamoto](https://github.com/fsmiamoto) | MIT |
| **ASCON Core** (`ascon_core.sv`, `asconp.sv`, `config.sv`, `functions.sv`, `register.sv`) | [Robert Primas](https://rprimas.github.io) | CC0 1.0 |
| **ASCON Demo Integration** (top-level FSM, VGA display controller, PS/2 driver, web verifier) | Project contributor | — |

### Additional References

- [ASCON Official Site](https://ascon.iaik.tugraz.at/) — NIST Lightweight Cryptography Standard
- [jvitkauskas/Altera-Cyclone-IV-board-V3.0](https://github.com/jvitkauskas/Altera-Cyclone-IV-board-V3.0)
- [filippovf/KitEasyFPGA](https://github.com/filippovf/KitEasyFPGA) (Portuguese)
- [VGA Controller Reference](https://forum.digikey.com/t/vga-controller-vhdl/12794)

---

## License

The base VGA project is licensed under the [MIT License](./LICENSE) by Francisco Miamoto.  
The ASCON core files are licensed under [CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/) by Robert Primas.
