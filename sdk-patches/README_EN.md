**English** | [Português](README.md)

# SDK patches

`bl616-e907-interrupt-fix.patch` fixes freezes/crashes with USB audio on BL616 — see [../docs/STABILITY_FIX_EN.md](../docs/STABILITY_FIX_EN.md).

Apply from this repository's root (SDK in `../bouffalo_sdk`):

```bash
git -C ../bouffalo_sdk apply --check "$PWD/sdk-patches/bl616-e907-interrupt-fix.patch"
git -C ../bouffalo_sdk apply "$PWD/sdk-patches/bl616-e907-interrupt-fix.patch"
```

`SDK_BASE.txt` records the SDK repository and commit the patch was generated against.
