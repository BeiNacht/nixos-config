# Guild Wars 1 on Asahi Linux (test) Implementation Plan

> **For agentic workers:** This plan is executed by the user on the machine itself. It covers disk partitioning,
> rebooting into recovery, and booting Linux, none of which an agent can do from a macOS session. An agent's role is
> to answer questions and diagnose failures while the user works through it. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Measure whether Guild Wars 1 runs noticeably faster under Fedora Asahi Remix (muvm + FEX + Proton/DXVK on
Honeykrisp) than under macOS (MetalSharp, wined3d → WineMetalGL), on the MacBook Pro M1 Pro, at 120 Hz.

**Architecture:** Fedora Asahi Remix dual-boots next to macOS. Steam runs in muvm (a microVM providing 4K pages), with
x86 code emulated by FEX. GW renders through Proton's DXVK on Asahi's Vulkan driver. FPS is compared at the same spots
on both systems.

**Tech Stack:** Asahi installer, Fedora Asahi Remix (KDE), muvm, FEX, Steam, Proton, DXVK HUD; on macOS, MetalSharp 1.3.0 with the Metal HUD.

**Spec:** `docs/superpowers/specs/2026-11-16-gw1-asahi-test-design.md`

## Global Constraints

- Machine: MacBookPro18,1 (M1 Pro). The other MacBook is out of scope.
- Linux partition: about 80 GB, taken from the about 250 GB of unallocated APFS space.
- Kernel ≥ 6.18.4 (needed for fixed 120 Hz on the internal panel; no VRR).
- Back up macOS before the installer resizes anything.
- No changes to this flake or to the macOS MetalSharp setup.

## Review Focus

- The 120 Hz option is missing for M1 Pro: write it down as a finding and keep going at 60 Hz. With the panel at 60 Hz, FPS is still comparable.
- Steam starts natively instead of in muvm, or Steam fails to start: check with `ps aux | grep muvm` (Task 3, Step 3).
- GW falls back to wined3d instead of DXVK: the HUD must show the DXVK version and the driver (Task 4, Step 2).
- GW is the "Reforged" Steam build and needs the Steam client running. Don't try to start `Gw.exe` outside Steam.
- The macOS numbers are taken under different conditions than the Linux ones: use the same spots, resolution and in-game settings (Task 1, Step 2).

---

### Task 1: macOS baseline

**Files:** none. Write the results into the Results table at the end of this plan.

- [ ] **Step 1: Turn on the Metal HUD in MetalSharp**

  Turn on MetalSharp's Metal HUD in Settings. This is the same switch as `"metalHud": true` in `~/.metalsharp/configs/config.json`.
  Expected: an FPS overlay shows in the top corner in GW.

- [ ] **Step 2: Record the baseline**

  In GW, at native resolution with the current in-game settings, stand still for 30 s at each of these spots: (a) a busy
  town (Kamadan or Lion's Arch); (b) an explorable area just outside it. Note the average FPS and the in-game settings.
  Expected: two numbers in the Results table.

### Task 2: Install Fedora Asahi Remix

**Files:** none

- [ ] **Step 1: Back up and get ready**

  Run a full Time Machine or Vorta backup, plug in the power adapter, and update macOS.
  Expected: the backup finishes without errors.

- [ ] **Step 2: Run the installer**

  In macOS Terminal: `curl https://alx.sh | sh`. Choose "resize an existing partition", give Linux 80 GB, and pick
  "Fedora Asahi Remix – KDE Plasma".
  Expected: the installer says to shut down and finish in recovery.

- [ ] **Step 3: Finish in recovery**

  Shut down. Hold the power button until the boot options appear. Select the new Asahi volume and follow the prompts
  (you'll need your macOS user password).
  Expected: the Mac reboots into Fedora's first-boot setup. Hold the power button at startup to choose between macOS and Fedora.

- [ ] **Step 4: Update and check the kernel**

  Run: `sudo dnf upgrade --refresh`, reboot, then `uname -r`
  Expected: kernel version ≥ 6.18.4.

### Task 3: 120 Hz and Steam in muvm

**Files:** none

- [ ] **Step 1: Set 120 Hz**

  In KDE System Settings → Display & Monitor, select the internal display and pick a refresh rate of 120 Hz.
  Expected: 120 Hz is available and applies. If it isn't offered, write down "60 Hz only" and continue.

- [ ] **Step 2: Install Steam**

  Run: `sudo dnf install steam`
  Expected: it installs without errors.

- [ ] **Step 3: Start Steam and check that it runs in muvm**

  Start Steam from the app menu, log in, and while it's running, run `ps aux | grep -c muvm` in a terminal.
  Expected: Steam opens, and the count is ≥ 2 (muvm is running and not just the grep).

### Task 4: Guild Wars on Proton/DXVK

**Files:** none

- [ ] **Step 1: Install GW and configure Proton**

  In Steam, install Guild Wars. Then go to Properties → Compatibility, choose "Force the use of a specific Steam Play
  compatibility tool", and pick the newest stable Proton. Under Launch Options, enter `DXVK_HUD=fps,devinfo %command%`.
  Expected: the install finishes.

- [ ] **Step 2: Launch and check the renderer**

  Start GW.
  Expected: the game reaches the login screen, and the HUD in the top left shows the DXVK version, the Apple GPU through
  the Asahi/Honeykrisp Vulkan driver, and FPS. If the game won't start or the screen is black, try Proton Experimental
  once, then stop and report the symptom.

- [ ] **Step 3: Measure**

  Use the same spots, resolution and in-game settings as in Task 1, Step 2, for 30 s each.
  Expected: two FPS numbers in the Results table.

- [ ] **Step 4: Decide**

  Compare the two sets of numbers. If Asahi is noticeably faster, the next step is a new brainstorm: either keep Fedora
  or bring it into this flake (`nixos-apple-silicon`). If it isn't faster, remove Asahi following the rollback in the spec.

## Results

| Spot | macOS (WineMetalGL) FPS | Asahi (DXVK, muvm) FPS |
|---|---|---|
| Town | | |
| Explorable | | |

Panel refresh on Asahi: ____ Hz · Kernel: ____ · Proton: ____ · In-game settings: ____
