**English** | [Português](STABILITY_FIX.md)

# Stability fix: USB audio freeze / crash on BL616 (E907)

## Symptoms

- A few seconds to ~3 minutes after a game opens the dongle's USB audio device (speaker / haptics), the controller input **freezes** (the game keeps running; the character keeps the last direction) or the dongle **crashes**.
- UART shows `exception_entry` with `mcause=0x380f000b` (an `ecall` treated as an unknown exception), sometimes preceded by `irq :7 unregistered` (the FreeRTOS tick treated as an unknown interrupt).
- Workaround before the fix: disable the dongle's audio (MEDIA) device in Windows.

## Root cause

The BL616 uses a T-Head E907 core with a CLIC interrupt controller. On this core `mcause` carries more than the trap code: bits 23:16 hold **MPIL** (the interrupt level that was active before the trap), and `mret` restores the current interrupt level from it.

1. **Trap dispatch mask.** The SDK's FreeRTOS RISC-V port masked `mcause` with `0x807FFFFF`, which keeps MPIL. When MPIL was non-zero, an `ecall` (task yield) no longer compared equal to 11 and the tick no longer matched `0x80000007`, so both fell into the generic handlers (`mcause=0x380f000b`, `irq :7 unregistered`). Bouffalo changed this same mask to `0x800003FF` in upstream SDK 2.3.38.
2. **Interrupt level leaking into tasks.** With `CONFIG_HIGH_ISR_STACK`, the low-level IRQ path saves `mintstatus`/`mcause` in a single global context, re-enables interrupts and restores them at the end. A nested interrupt overwrites that global, so the outer handler returns with MPIL = `0x0f`. The next `mret` then resumes a **task at interrupt level 0x0f**, which masks every interrupt of that level (USB, Bluetooth). Input stops flowing: that is the freeze.
3. **Task-only calls from ISRs.** `taskEXIT_CRITICAL()` re-enables interrupts even when called inside an ISR, and `portYIELD()` executes `ecall` inside an ISR. Both open the door to the nesting above.

USB audio makes it much more likely because the isochronous OUT endpoint interrupts at ~1 kHz on top of the Bluetooth traffic.

## What the patch changes (`sdk-patches/bl616-e907-interrupt-fix.patch`)

All changes are in the SDK's FreeRTOS RISC-V port (`components/os/freertos/portable/GCC/RISC-V/common`) and the BL616 startup code. Tags in the source comments make each change easy to find:

| Tag | File | Change |
|-----|------|--------|
| `MASK_OFFICIAL` | `portASM.S` | Trap dispatch masks `mcause` with `0x800003FF` (same as upstream 2.3.38+) |
| `NEST_FIX` | `portmacro.h` | Inside an ISR (`TrapNetCounter != 0`), `portENABLE_INTERRUPTS()` does not re-enable MIE and `portYIELD()` switches context directly instead of `ecall` |
| `MPIL_EXIT` | `portContext.h` | When restoring a task context (`TrapNetCounter == 0`), MPIL is cleared from `mcause` before `mret`, so tasks always resume at interrupt level 0 — **this is the change that stopped the freezes** |
| `EXC_RA_DIAG` | BL616 `interrupt.c` | Diagnostic: on an exception, prints task name, `ra` and `a0`–`a2` (`[EXC]` line) |

The patch file itself is the authoritative description; the table summarizes it.

## Diagnostics left in the firmware (project side)

| Output | Meaning |
|--------|---------|
| `[MON] free: ...` | Every 2 s: free stack per task. Steady values = no leak |
| `[BLKISR] ...` | A blocking FreeRTOS call was made inside an ISR. Firmware stops; run `addr2line` on the `ra=` address |
| `[BLKTASK] ...` | A task blocked while running at a non-zero interrupt level (should not happen with the patch) |
| `[EXC] ...` | CPU exception with the caller address |

`printf` inside interrupt handlers is suppressed (`debug_log.h`, `usb_config.h`) because the SDK log lock is not ISR-safe.

## Test status (2026-12-10)

- Hours of normal play with haptics, no freezes or crashes; `[MON]` stack values stable.
- Not yet tested: controller **speaker** audio and **microphone**.
- One `memcpy` misaligned-load exception (garbage pointer) was seen once mid-investigation and not reproduced since.
