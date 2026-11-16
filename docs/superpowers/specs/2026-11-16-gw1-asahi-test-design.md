# Guild Wars 1 on Asahi Linux (test) — short design

## Intent

Find out whether Guild Wars 1 (Steam, "Guild Wars Reforged", appid 29720) runs noticeably faster
on the MacBook Pro (M1 Pro, MacBookPro18,1) under Asahi Linux than on macOS. On macOS the only
working DX9 path is Wine's wined3d → OpenGL (WineMetalGL), which isn't faster than plain Wine.
This is a test ("does it work at all?"), not a permanent setup yet.

## Why Asahi

Every Vulkan-based DX9 path on macOS was tested in MetalSharp 1.3.0 (FEX build) and failed in
MoltenVK:

| Path | Result |
|---|---|
| wined3d → OpenGL (WineMetalGL) | runs, not faster |
| MetalSharp DXVK 3.1.1 (i386) → MetalSharp MoltenVK | shaders fail (`*Reduction` undeclared), black screen |
| upstream DXVK 2.7.1 / 1.10.3 → MetalSharp MoltenVK | same shader error |
| DXVK 2.7.1 / 1.10.3 → official MoltenVK 1.4.2 | no `geometryShader` / `shaderCullDistance`, no device |
| wined3d → Vulkan → MetalSharp MoltenVK | Metal rejects every pipeline (`user(locn8)` mismatch) |
| dgVoodoo2 (DX9→DX11) → Mullion | crash in dgVoodoo `d3d9.dll+0x74668` |

Asahi has a real Vulkan driver (Honeykrisp) and runs x86 games via FEX inside muvm, a microVM
that provides 4K pages. Proton's DXVK there doesn't go through MoltenVK.

## Approaches

- **A) Fedora Asahi Remix, dual-boot (chosen).** The official distro; muvm + FEX + Steam are
  preconfigured. Fastest route to a real answer. Not managed by this flake.
- **B) NixOS via `nixos-apple-silicon` in this flake.** Fits the repo, but the muvm/FEX/Steam
  stack has to be put together by hand. Too much work before knowing whether GW is even faster.
  Revisit only if A shows a clear win. Candidates then: `rowanG077/nix-x86-on-aarch64` (module for
  Wine/Steam, muvm on 16K hosts) or `sm-idk/asahi-steam`; see nixos-apple-silicon discussion #547.
  No binary cache, so the Asahi kernel builds locally.
- **C) Stay on macOS.** Exhausted (see table above) until MetalSharp fixes its MoltenVK.

## Goals / non-goals

- Goal: GW runs in muvm through Proton/DXVK, with the FPS measured at the same spot as on macOS.
- Goal: confirm whether the internal panel runs at 120 Hz (fixed, kernel ≥ 6.18.4; no VRR).
- Non-goals: NixOS integration, the other MacBook, using Linux as a daily driver, and changes to the macOS setup.
- Anti-goal: losing macOS data. Back up before resizing the disk.

## Constraints

- About 250 GB of APFS space is unallocated. Give Asahi about 80 GB (Fedora + Steam + Proton + GW, which is 4 GB).
- muvm costs about 20% performance, per Asahi.
- The Asahi installer is the official `curl https://alx.sh | sh`. It runs in macOS Terminal, and you have to finish it by
  booting into recovery (power button held) and following the on-screen steps.

## Steps

1. Back up macOS (Time Machine / Vorta). Plug in the power adapter.
2. In macOS Terminal: `curl https://alx.sh | sh`. Choose to resize macOS, give Linux about 80 GB, and pick Fedora Asahi Remix (KDE).
   Then finish the install as the installer instructs.
3. Boot into Fedora and run `sudo dnf upgrade --refresh`. Check that `uname -r` is ≥ 6.18.4.
4. In KDE System Settings → Display, set the internal panel to 120 Hz. Write down whether the option is there.
5. Install Steam with `sudo dnf install steam`. On Fedora Asahi, Steam launches through muvm + FEX.
   Log in and install Guild Wars.
6. In GW's Steam properties, force a Proton version. Set the launch options to `DXVK_HUD=fps,devinfo %command%`.
7. Start GW. The HUD must say DXVK on the Honeykrisp driver, not wined3d. Compare the FPS at the same spot (a town and an
   explorable area) with macOS.

## Success

GW runs, and its FPS is noticeably higher than on macOS's OpenGL path (ideally near 120 in towns).

## Rollback

To remove Asahi, follow the Asahi docs: delete the Linux partitions and the stub APFS container with `diskutil`,
then grow the macOS container back. macOS's MetalSharp setup is unaffected. There, `Wow64\x86 = libwow64fex.dll`
stays as the fix for MetalSharp's FEX migration bug.

## Left to the builder

The exact Proton version (start with the newest stable one, then Proton Experimental), and GW's in-game graphics settings.
