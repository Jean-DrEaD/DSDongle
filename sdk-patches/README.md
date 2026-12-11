[English](README_EN.md) | **Português**

# Patches do SDK

`bl616-e907-interrupt-fix.patch` corrige os congelamentos/travamentos com áudio USB no BL616 — veja [../docs/STABILITY_FIX.md](../docs/STABILITY_FIX.md).

Aplicar a partir da raiz deste repositório (SDK em `..\bouffalo_sdk`):

```powershell
git -C ..\bouffalo_sdk apply --check "$PWD\sdk-patches\bl616-e907-interrupt-fix.patch"
git -C ..\bouffalo_sdk apply "$PWD\sdk-patches\bl616-e907-interrupt-fix.patch"
```

`SDK_BASE.txt` registra o repositório e o commit do SDK usados como base do patch.
