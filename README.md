<div align="center">

# 🐾 MuMu Magisk 1-Click

**Install Magisk Kitsune on your chosen MuMu Player 12 instance with one command.**

[![Stars](https://img.shields.io/github/stars/Jordan231111/mumu-magisk-1click?style=social)](https://github.com/Jordan231111/mumu-magisk-1click/stargazers) ![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows&logoColor=white) ![MuMu](https://img.shields.io/badge/MuMu-Player%2012-success) ![License](https://img.shields.io/badge/License-CC%20BY--NC--ND%204.0-lightgrey) [![Telegram](https://img.shields.io/badge/Telegram-join-26A5E4?logo=telegram&logoColor=white)](https://t.me/+6EreKfc983UzMjgx)

</div>

---

## ⚡ Quick start

On **Windows 10 or 11**, install [MuMu Player 12](https://www.mumuplayer.com/download/) first. Create an **Android 12 or 12L** instance, back it up, and **open only the instance you want to root**. If you have both editions installed, the default is Global.

Open **Command Prompt** or **PowerShell** in a writable folder you trust. Review [the launcher](GetKitsune.cmd), then copy this whole line and press Enter.

```cmd
cmd.exe /d /c "curl.exe -qfsSO -m 45 https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/GetKitsune.cmd && .\GetKitsune.cmd"
```

No ZIP, Git, or separate Setup step is needed. This saves [GetKitsune.cmd](GetKitsune.cmd) in the current folder, replacing a previous copy. It fetches **only the five required files** (about 13 MB), verifies their SHA-256 hashes, then runs `Kitsune.bat install`. Keep the console open.

### Finish the on-screen prompts

1. Approve Windows UAC if prompted. Check the instance name and number printed by the helper.
2. When **Kitsune Mask** requests root, choose **Remember choice forever → Allow**. The helper can reopen Kitsune to refresh the permission.
3. Choose **Install → Direct Install (modify /system directly) → LET'S GO**. Wait for **All done!** and press Enter in the console. Leave the app's Reboot button untouched.
4. After the restart, grant **[SharedUID] Shell** in Kitsune. If the prompt expires, open **Superuser**, enable the Shell switch and follow the console prompt.

Wait for **Qualification boot 1 passed** and the final qualification message. The helper verifies the system files, checks the Shell grant, turns off MuMu's built-in root and cold-boots to verify Kitsune.

### Which instance gets rooted?

- **One running** — the helper selects that instance in the chosen installation.
- **Several running** — it selects the most recently started one. Switching windows does not change the order.
- **None running** — it checks the last launch timestamps, then the launch logs if the timestamps are missing or tied. If history can't identify a guest, it selects the only Android 12 guest or asks you to choose from a numbered list.
- **Android 15 selected** — it stops before changing that guest. Start the desired Android 12 instance instead.

To choose an index explicitly, add `--instance 2` **inside the closing quote** after `.\GetKitsune.cmd`. Replace 2 with your index. Use `--edition chinese` for Chinese MuMu when both editions are present. You can also run `.\GetKitsune.cmd --instance 2` from the folder where you saved it.

<details>
<summary><b>Already have the ZIP or a clone?</b></summary>

[Download the ZIP](https://github.com/Jordan231111/mumu-magisk-1click/archive/refs/heads/main.zip), choose **Extract All**, then open a terminal in that folder. The full package includes the optional tools. Use this command and follow the same prompts.

```cmd
.\Kitsune.bat install
```

</details>

<details>
<summary><b>Windows settings only — optional Setup command</b></summary>

`Setup.bat` enables MuMu vendor root and writable storage on **every matching Android 12 instance** in the selected installation(s). It does not install Kitsune. Avoid running Setup after qualification because it can turn the competing root provider back on. If the settings are already applied, Setup reports zero changes.

Close MuMu first. Double-click `Setup.bat` in the ZIP or paste this into a terminal in a new folder.

```cmd
cmd.exe /d /c "(if not exist scripts mkdir scripts) && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/Setup.bat -o Setup.bat && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/scripts/MuMuConfig.ps1 -o scripts\MuMuConfig.ps1 && Setup.bat"
```

</details>

### How the installer works

The one-line command downloads the launcher from this repository. It gets the runtime files from one pinned commit before requesting elevation. The launcher keeps the same instance through preparation, finalization and verification. It rechecks the verified copies under `%LOCALAPPDATA%\MuMu-Magisk-1Click` on repeat runs. A download or verification failure stops the launcher before installation. If the cache is damaged, move the reported version folder aside and rerun the command.

MuMu's vendor daemon remains available until the direct-system files pass verification. Cleanup checks the vendor files against their captured hashes and backups before removing them in a private mount namespace. Each qualification boot checks that Android Shell has authorized Magisk access and exactly one stable Magisk daemon is running.

The guided installation and three consecutive qualification boots passed on MuMu Global 6.8.24 on Windows 10 with an Android 12L (SDK 32) disposable guest. Other builds and the Chinese edition can differ. A bounded `sys.boot_completed=1` probe verifies readiness independently of the Windows process format ([issue #7](https://github.com/Jordan231111/mumu-magisk-1click/issues/7)). If MuMuManager stalls while reconnecting ADB, the helper checks the guest's boot ID before reusing MuMu's bundled ADB connection.

### MuMu updater path repair

On MuMu Global 6.3.1, an observed official V1-to-V2 migration installed engine bases under `nx_device\12.0\vms` and `nx_device\15.0\vms` while manager-generated instance metadata referenced the newly configured `{InstallRoot}\vms` root. That mismatch caused launch failure `VERR_PATH_NOT_FOUND`; it was not caused by an Android guest patch.

The repair discovers configured engine/VMS paths, validates the VDI header, and creates a junction only for one unambiguous engine-local base. Existing old-layout bases remain in place; invalid, outside-root, or ambiguous targets fail closed.

---

## 📦 What's bundled

Everything you need after rooting is already in the [`Tools/`](Tools/) folder — install these **inside** MuMu once Magisk is running:

| Tool | What it's for |
| --- | --- |
| [Magisk Kitsune](Tools/app-release.apk) | Exact [v31.0-25fa2159](https://github.com/Jordan231111/KitsuneMagisk/releases/tag/v31.0-25fa2159) APK (`31.0-kitsune`, version code `31000`). **Install this first.** |
| [NeoZygisk](Tools/NeoZygisk-v2.3-282-8b12252-release.zip) | Zygisk engine — required for most modern root modules. |
| [Vector](Tools/Vector-v2.0-3043-Release.zip) | Module framework (the [successor to LSPosed](https://github.com/JingMatrix/Vector)). |
| [Hide My Applist (HMA-OSS)](Tools/HMA-OSS-oss-161-release.apk) | Hides root from apps that look for it. [Source](https://github.com/frknkrc44/HMA-OSS). Install the APK, then enable it in Vector. |
| [MT Manager](Tools/mtmanager.apk) | The go-to root file manager / APK editor. [Official site](https://mt2.cn/). |
| [CorePatch](Tools/core-patch-4.9.apk) | Lets Android install/patch apps with mismatched signatures. [Source](https://github.com/LSPosed/CorePatch). |

> You can also drag any of these onto the MuMu window to install them.

---

## 👉 Optional manual installation and modules

If you finished Quick start, Kitsune is already installed. Skip the manual installation steps below. The extra modules and apps are optional and are available in the full ZIP.

> 🎞️ **Heads up — the videos are slightly out of date.** They flash **LSPosed**, which is now replaced by the bundled **[Vector](Tools/Vector-v2.0-3043-Release.zip)** (a drop-in successor — same steps), and they download a couple of tools by hand that are now **bundled in [`Tools/`](Tools/)**, so your version is a little shorter. The flow is otherwise identical.

**🎬 [Part 1 — root + Play Store](https://www.youtube.com/watch?v=bBj8CE55lpk)**

1. Open MuMu, start your instance, and accept the **root permission** prompt.
2. Install **Magisk Kitsune** (the app appears as **Kitsune Mask**) — drag [`Tools/app-release.apk`](Tools/app-release.apk) onto the MuMu window, open it, let it finish, and reboot the instance if asked.
3. Sign in to the Play Store.

**🎬 [Part 2 — modules, Core Patch & hiding root](https://www.youtube.com/watch?v=XGNkyvmAckE)**

1. Copy the tools into MuMu — use the **shared-folder button** in MuMu's sidebar, or drag a file straight onto the window.
2. In **Kitsune Mask → Modules → Install from storage**, flash the **[NeoZygisk](Tools/NeoZygisk-v2.3-282-8b12252-release.zip)** and **[Vector](Tools/Vector-v2.0-3043-Release.zip)** ZIPs.
3. Install the apps (APKs): **[Hide My Applist](Tools/HMA-OSS-oss-161-release.apk)**, **[MT Manager](Tools/mtmanager.apk)**, **[CorePatch](Tools/core-patch-4.9.apk)**.
4. Open **Vector** (*LSPosed* in the video) → enable **CorePatch** and **Hide My Applist** as modules, set scope to **System Framework**, and turn on CorePatch's options.
5. Hide root where you want it: **Kitsune Mask → Configure MagiskHide** plus **Hide My Applist → App manage**, then restart the instance.

> 💡 **ZIP vs APK:** a **ZIP** is a Magisk module — flash it *inside Kitsune Mask*. An **APK** is a normal app — install it directly. Mixing them up causes the *"unzip error"* you'll see in the video when HMA is flashed as a module by mistake.

---

## ↩️ Undo / Restore

Restore replaces managed Windows configuration files with the **first valid .bak copies**. This also reverses later edits to those files. Keep any later edits you need before restoring. Existing backups remain available for repeat restores. Restore only reinstates an association when the default is still empty and the backup matches the selected installation. It leaves a later user choice, repaired base junctions, Android files and installed apps in place. Use your instance backup to undo Android changes.

**Easiest:** download the ZIP (if you haven't), then double-click **`RestoreMuMuConfig.bat`**.

**One command:**

```cmd
cmd.exe /d /c "(if not exist scripts mkdir scripts) && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/RestoreMuMuConfig.bat -o RestoreMuMuConfig.bat && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/scripts/MuMuConfig.ps1 -o scripts\MuMuConfig.ps1 && RestoreMuMuConfig.bat"
```

---

## ❓ FAQ & troubleshooting

#### What are the risks?
These scripts run with administrator privileges. Windows Setup asks you to shut down active guests first. It can stop matching MuMu background processes and services, change per-user file associations, and enable vendor root. Kitsune changes Android system files. Keep a backup or an export of your instance. Review [the Windows helper](scripts/MuMuConfig.ps1), [the Android workflow](scripts/Kitsune.ps1) and [the guest script](scripts/mumu-guest-sanitize.sh) before proceeding.

#### Windows or an antivirus product blocked a file
Stop and verify its source and integrity. A warning alone does not tell you whether a file is safe. Use a fresh copy from the reviewed repository if the contents differ.

#### The command did nothing or curl reported error 3
Use the copy button on the Quick start command. The URL begins with `https://raw.githubusercontent.com/` and has no backslashes. The backslash in `.\GetKitsune.cmd` belongs there. If you ran `Setup.bat` and saw a file count, you ran Windows settings only. Open the intended guest and use Quick start for Kitsune.

#### It says "No MuMu install found"
MuMu 12 isn't installed where the tool can see it. Install it first ([Global download](https://www.mumuplayer.com/download/)), open it once, then re-run.

#### Setup opens and immediately closes
Use the current files and extract the complete ZIP before running `Setup.bat`. Launching without arguments now keeps the result visible, including missing-file and startup errors. The launchers handle the downloaded-file marker on their bundled helpers; Windows otherwise blocks unsigned downloaded scripts under [RemoteSigned](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1). Administrator detection also works when the Windows Server service is stopped. Launching from PowerShell 7 is supported: each launcher uses Windows PowerShell's own modules without changing your permanent environment.

If it still fails, open Command Prompt in the extracted folder, run `Setup.bat`, and share the error shown above the pause. Automation can set `MUMU_NO_PAUSE=1` to skip the final pause while preserving the exit code.

#### No eligible instance, invalid config, or a locked file
Create an Android 12 guest and start it once. Wait for MuMu’s updater to finish. Close the player, back up the instance, and run `Setup.bat --dry-run` to locate missing settings or invalid paths. An incomplete backup must be checked manually. Don’t replace it with a modified config. For several installations, use `--install-root` with the exact folder and specify the edition.

#### Installation was interrupted
Use the same instance and installation for every action. With the one-line download, run `.\GetKitsune.cmd prepare` before Direct Install or `.\GetKitsune.cmd finalize` after it finishes. You can append `--instance N` to either command. With the ZIP, use `.\Kitsune.bat` instead. If Android closes Kitsune during a Play Services update, reopen Kitsune and finish Direct Install. To recheck a completed installation, run `.\GetKitsune.cmd qualify --boots 3`. If ADB times out, close and restart that guest before retrying. If the helper reports a recovery or identity mismatch, preserve the recovery files and investigate before continuing.

#### Kitsune only shows "Select and Patch a File"
MuMu's root toggle enables its root provider; Kitsune still needs its own permission grant. The bundled app hides Direct Install when its root request fails, and it can retain that failed state after a missed or late permission dialog. Run `.\GetKitsune.cmd prepare`, select **Remember choice forever → Allow**, and let the helper verify root and reopen the app before continuing.

Older versions of this helper also disabled MuMu's root daemon too early. Rebooting before Direct Install could then leave Kitsune without bootstrap root. The current helper keeps that daemon enabled through preparation and recovers the older change only when the init file exactly matches its recorded backup plus the known edit. If System Mode files already exist, use `.\GetKitsune.cmd finalize` instead; preparation refuses to re-enable the competing root provider.

#### Do I have to restart Windows?
No. The launchers use process-scoped `RemoteSigned`; they do not change any permanent Windows setting.

#### I have both Global and Chinese MuMu
Kitsune selects Global by default. To target Chinese MuMu, use `.\GetKitsune.cmd --edition chinese` and open the desired Chinese guest first.

#### Where do I type the one command?
Press <kbd>Win</kbd>, type `cmd`, press Enter, paste the command, press Enter. Use the copy button on the first command block so the URL stays intact.

---

## 🔧 Advanced & transparency

<details id="-exactly-what-it-changes">
<summary><b>📋 Exactly what it changes (and what it doesn't)</b></summary>

<br>

**Per Android 12 instance** in the selected edition. Both customer settings and at least one VM disk setting must exist. Booleans and integer switches keep their types. Missing optional keys are skipped.

| File | Key | Set to |
| --- | --- | --- |
| `customer_config.json` | `setting.other_setting.root_mode` | `"1"` (root on) |
| `customer_config.json` | `setting.disk_share.mode.choose` | `"disk_share.mode.writable"` |
| `vm_config.json` | `system_vdi.sharable` / `vm.system_vdi.sharable` | `"Writable"` |
| `shell_config.json` | `player.uu_remote.should_show` | `"false"` (when present) |

**Optional privacy/debloat keys** — only changed if they already exist; no keys are invented:

| File | Key | Set to |
| --- | --- | --- |
| `customer_config.json` | `customer.apk_associate` | `"false"` |
| `customer_config.json` | `customer.app_keptlive` | `"false"` |
| `customer_config.json` | `customer.run_limitation` | `"false"` |
| `customer_config.json` | `setting.other_setting.apk_association` | `"0"` |
| `customer_config.json` | `setting.other_setting.app_keptlive` | `"0"` |
| `customer_config.json` | `setting.other_setting.run_limitation` | `"0"` |
| `…\Netease\…\configs\nx_main.json` | `nxmain.setting.apk_association` | `"0"` |

For the Windows **"Associate APK files"** behavior, MuMu also writes per-user file associations. Setup clears `.apk`, `.xapk`, and `.apks` **only if they currently point to MuMu**, and stores the previous value first so Restore can put it back.

**It does *not*:** add hosts/firewall rules, startup entries, services, or scheduled tasks; block `netease.com`/`easebar.com` (that breaks updates and login); run any silent installers; or use line-by-line text hacks (it parses real JSON).

</details>

<details>
<summary><b>🔍 How it finds your MuMu install</b></summary>

<br>

- Reads the Windows uninstall registry first, including custom `InstallLocation` paths.
- Also checks edition-specific NetEase registry entries and known `Program Files\Netease` paths on fixed drives.
- Reads `nx_device\*\configs\install_config.json` instead of assuming one engine directory or VMS location.
- Repairs a migrated base path only after validating one exact engine-local VDI candidate.
- Selects the running Android 12 instance, or the most recently launched instance when none is running.
- Setup matches only the selected edition’s numbered Android 12 folders in the configured VMS directory. Configured paths must be inside the installation. Ambiguous roots and unexpected links are refused.
- Also updates the user-level toggle in `%APPDATA%\Netease\MuMuPlayerGlobal\configs\nx_main.json` (or `MuMuPlayer` for Chinese) when present.
- Validates the selected configurations together before stopping processes or writing files. Creates `.bak` copies before the first write and uses staged replacement. If a later replacement fails, the helper attempts to roll back earlier replacements. A power loss can still interrupt the group. Keep `.backup` files if rollback fails.

This project is not pinned to any single MuMu build — it targets the MuMu 12 config schema and is covered by smoke tests. If a future release changes the keys, run with `--dry-run` first and [open an issue](https://github.com/Jordan231111/mumu-magisk-1click/issues) with the output.

</details>

<details>
<summary><b>⚙️ Command-line options</b></summary>

<br>

```cmd
Setup.bat --dry-run            :: show what would change, write nothing
Setup.bat --edition global     :: Global only
Setup.bat --edition chinese    :: Chinese only
Setup.bat --edition all        :: both editions
Setup.bat --install-root "D:\Android\MuMuPlayerGlobal-12.0"
Kitsune.bat install --instance 3 --boots 3
```

Restore accepts the Setup flags. Use `--json` for machine-readable Windows results. `--no-kill` leaves running processes alone. Close MuMu yourself first. Kitsune accepts `--edition`, `--install-root`, an optional numeric `--instance` and one to five `--boots`. The default is one qualification boot. Use `--help` on any launcher for details.

</details>

<details>
<summary><b>🔐 Trust — how the installer is verified</b></summary>

<br>

The bundled `MuMuInstaller_Global.exe` is the **official Windows bootstrap installer**. MuMu's API can advertise a newer player release while serving identical bootstrap bytes: on October 25, 2026 it advertised player **6.8.5** but still served the July `MuMu_6.0.1_...exe`. A bootstrap downloads the current player during installation; its filename does not pin the installed player version. This repository does not bundle a macOS DMG or an offline player image.

The **Update MuMu installer** workflow runs daily at **08:37 UTC** and can also be run manually from Actions. It resolves MuMu's API, permits HTTPS redirects only through the official API/CDN, and requires a successful final EXE response. It downloads the complete file into staging and checks its size, CDN MD5, SHA-256, and valid **NetEase Authenticode signature** before replacing the bundled EXE and [installer-url.txt](installer-url.txt). The standalone download and the updater use the same verification and publication logic. A failed transfer leaves the previous files in place. Publication replaces changed files individually and attempts rollback on failure. Preserve any reported recovery backup and rerun verification if publication is interrupted. Identical downloads produce no commit, while a new advertised release still updates metadata if the bootstrap is unchanged.

After the updated checkout passes the regression suites, the workflow commits these two files directly to the default branch using `GITHUB_TOKEN`. It does not wait for a bot PR to be approved or merged. Publication uses a normal push; branch protection or a concurrent branch update makes the job fail visibly. Ordinary CI verifies the committed file against its recorded hashes and signature without requiring it to match a moving upstream release.

To refresh or verify the download locally:

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\Update-MuMuInstaller.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\Update-MuMuInstaller.ps1 -VerifyOnly
```

No project can guarantee that every antivirus product will avoid a false positive, especially for admin scripts that stop emulator processes and edit emulator config files. This repo is kept as transparent as possible: no encoded PowerShell, VBS elevation helper, random temporary downloader, post-elevation self-update, obfuscation, persistence, credential access, hosts/firewall edits, antivirus exclusion, or antivirus tampering. Network downloads in the README are explicit and complete before the standard UAC prompt. The committed installer is the official Global MuMu installer resolved by CI from MuMu's API.

```text
https://api.mumuplayer.com/api/website/download_version_info?usage=1
https://api.mumuplayer.com/api/dl/win?channel=gw-win-download
```

</details>

<details>
<summary><b>🧪 Run the tests (developers)</b></summary>

<br>

```cmd
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File tests\Smoke.Tests.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File tests\Correctness.Tests.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File tests\GuestRecovery.Tests.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File tests\OneCommand.Tests.ps1
```

Run `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\tests\Run.Tests.ps1` for the regression suites used by CI. They build temporary Global and Chinese fixtures, use isolated registry keys, and verify discovery, setup, restore, boot detection, and installer updates. Coverage includes both MuMu process formats, absent process metadata, failed boot probes, interrupted downloads, invalid signatures, unchanged bootstraps, metadata-only releases, and rollback if one file cannot be replaced. Existing coverage includes UTF-8 preservation, dry runs, instance selection, process timeouts, guest recovery, and Kitsune authorization/finalization order. Launcher tests use help commands and dummy helpers when already elevated. README command tests use curl with local fixture URLs, check the five SHA-256 pins against the checkout, and exercise cold downloads, verified reuse, damaged caches and failed transfers. When publishing a new runtime, pin its Git commit and raw file SHA-256 values in `GetKitsune.cmd`. The four text files use Git’s LF bytes for these hashes. Selected suites also run in PowerShell 7. The normal regression suites clean up their fixtures and never install or launch MuMu. Run the smoke suite without `-SkipDownload` to additionally check live download resolution.

Benchmark isolated fixtures with `powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\tests\Benchmark.ps1 -Runs 5`. The timings are warm medians in milliseconds after one warm-up. Setup reuses existing backups. Polling uses simulated Manager and CIM results. The separate launcher measurement starts fresh Windows processes. There are no CI timing thresholds.

**Live tests are opt-in.** Run only on a machine authorized for disposable Android 12 instances. Close other players and avoid creating, deleting or renaming instances during the test. The test checks a free index with Manager and the directory list, verifies the new guest’s identity, then checks that identity again before cleanup. If ownership becomes uncertain the test refuses deletion. Inspect the reported test name manually in that case. `-TestConfiguration` tests a forced write failure and byte-for-byte restoration on that guest only. `-KitsuneInstall` also runs the actual interactive launcher, pinning the automatically selected test index. Use `-DownloadInstall` instead to test the one-line launcher with the pinned downloads and its verified local cache. Each `-Boots` count applies separately to ordinary boots and Kitsune qualification.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\tests\Boot.Integration.Tests.ps1 -InstallRoot 'C:\Program Files\Netease\MuMuPlayerGlobal-12.0' -Boots 3
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\tests\Boot.Integration.Tests.ps1 -Boots 3 -TestConfiguration -KitsuneInstall
```

</details>

---

## 🆘 Need help?

Join the Telegram group: **https://t.me/+6EreKfc983UzMjgx**

## ❤️ Support the project

If this saved you time, a small donation keeps it maintained — **[ko-fi.com/yejordan](https://ko-fi.com/yejordan)**. And a ⭐ on the repo genuinely helps!

## 🙏 Credits

- [Magisk Kitsune v31.0-25fa2159](https://github.com/Jordan231111/KitsuneMagisk/releases/tag/v31.0-25fa2159) · [Magisk (upstream)](https://github.com/topjohnwu/Magisk)
- [Vector](https://github.com/JingMatrix/Vector) (successor to LSPosed) · [Hide My Applist (HMA-OSS)](https://github.com/frknkrc44/HMA-OSS) · [CorePatch](https://github.com/LSPosed/CorePatch)
- [MuMu Player](https://www.mumuplayer.com/)

## ⚖️ Disclaimer

For educational and development use. Root access and a writable system can affect emulator stability and security — only use it on instances you're prepared to modify and restore.

## 📄 License

[CC BY-NC-ND 4.0](LICENSE.md).
