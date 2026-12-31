<div align="center">

# 🐾 MuMu Magisk 1-Click

### Root MuMu with Magisk Kitsune and reduce MuMu ads in one command.

[![Stars](https://img.shields.io/github/stars/Jordan231111/mumu-magisk-1click?style=social)](https://github.com/Jordan231111/mumu-magisk-1click/stargazers) ![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows&logoColor=white) ![MuMu](https://img.shields.io/badge/MuMu-Global%20%26%20Chinese-success) ![License](https://img.shields.io/badge/License-CC%20BY--NC--ND%204.0-lightgrey) [![Telegram](https://img.shields.io/badge/Telegram-join-26A5E4?logo=telegram&logoColor=white)](https://t.me/+6EreKfc983UzMjgx)

</div>

---

## ⚡ Quick start

1. Install [MuMu Player](https://www.mumuplayer.com/download/) on **Windows 10 or 11**.
2. In **Multi-Instance Manager**, create or choose an **Android 12 or 12L** instance.
3. Back up your data, then **open only the instance you want to root**.

After rooting, the installer reduces **MuMu ads and tracking**. It leaves in-game ads and DNS settings alone. To skip debloating, add `--no-debloat` before the final quote in Option A.

> 💡 Have both editions? The installer picks **Global** first. For **Chinese** MuMu, add `--edition chinese` before the final quote in Option A.

### 🟢 Option A — One command (recommended)

Press <kbd>Win</kbd>, type `cmd` and hit <kbd>Enter</kbd>. Paste this line and hit <kbd>Enter</kbd> again. PowerShell works too.

```cmd
cmd.exe /d /c "curl.exe -qfsSO -m 45 https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/GetKitsune.cmd && .\GetKitsune.cmd"
```

<details>
<summary><b>📦 Option B — Download the ZIP</b></summary>

[⬇️ Download the ZIP](https://github.com/Jordan231111/mumu-magisk-1click/archive/refs/heads/main.zip) → **Extract All** → open the folder containing `Kitsune.bat`. Type `cmd` in File Explorer’s address bar, press <kbd>Enter</kbd> and run this command.

```cmd
Kitsune.bat install
```

</details>

## 👉 Finish in MuMu

1. Click **Yes** if Windows asks for permission. Keep the command window open.
2. When **Kitsune Mask** asks for root access, choose **Remember choice forever → Allow**.
3. In Kitsune, tap **Install → Direct Install (modify /system directly) → LET'S GO**.
4. Wait for **All done!** Skip **Reboot** and press <kbd>Enter</kbd> in the command window.
5. After MuMu restarts, tap **Grant** for **Shell**. If you miss the prompt, open **Superuser**, enable **[SharedUID] Shell** and press <kbd>Enter</kbd> when asked.

✅ Wait until the installer says Kitsune **is qualified** on your instance.

---

## ❓ FAQ & troubleshooting

<details>
<summary><b>Already rooted? How does ad filtering work?</b></summary>

Already installed Kitsune with this tool? Open your instance and add `debloat` before the final quote in Option A. With the ZIP, run `.\Kitsune.bat debloat`.

The installer verifies root, disables the supported MuMu Store and unused factory accelerator, and limits launcher access to app usage history. It blocks six MuMu domains in Android unless you have a custom hosts file. MuMu search and recommendations may stop working. Google Play stays enabled.

It also switches off cached startup ads for this MuMu edition on Windows. It backs up the shared ad cache and marks it read-only when changed. Some MuMu ads and tracking may remain.

The installer hides the trial button on supported Desktop and Start Menu shortcuts. To cover launches from **Multi-Instance Manager** too, type `HIDE` instead of pressing Enter in step 4. This affects all Android 12 players in that edition and can hide Phone Model, Lineup Assistant and Game Tool Collection. Run `.\GetKitsune.cmd restore-ui` to restore the toolbar.

</details>

<details>
<summary><b>Which instance gets rooted?</b></summary>

The tool picks the most recently started instance that’s still running. If all are closed, it checks which one you launched last. If the choice is unclear, it asks you to pick a number.

To choose a specific instance, add `--instance 2` before the final quote in Option A. Replace `2` with your instance number.

</details>

<details>
<summary><b>Do I need a specific MuMu version?</b></summary>

The installer checks for **Android 12 or 12L**. You don’t need to match a specific MuMu release.

</details>

<details>
<summary><b>Installation stopped. How do I resume?</b></summary>

Reopen the same instance. Run the matching command in the folder where you started.

| Where you stopped | Run |
| --- | --- |
| Before Direct Install | `.\GetKitsune.cmd prepare` |
| After **All done!** | `.\GetKitsune.cmd finalize` |
| Check an existing installation | `.\GetKitsune.cmd qualify` |

Using the ZIP? Replace `.\GetKitsune.cmd` with `.\Kitsune.bat`.

</details>

<details>
<summary><b>⚙️ Windows settings only — Setup & Restore</b></summary>

**Skip this for Kitsune.** Setup turns on MuMu’s built-in root and writable storage for **all Android 12 instances** in the selected edition.

Close MuMu. Double-click **Setup.bat** in the extracted folder or run this in a new folder.

```cmd
cmd.exe /d /c "(if not exist scripts mkdir scripts) && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/Setup.bat -o Setup.bat && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/scripts/MuMuConfig.ps1 -o scripts\MuMuConfig.ps1 && Setup.bat"
```

To restore Windows settings, double-click **RestoreMuMuConfig.bat** or use this command.

```cmd
cmd.exe /d /c "(if not exist scripts mkdir scripts) && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/RestoreMuMuConfig.bat -o RestoreMuMuConfig.bat && curl.exe -fL https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/scripts/MuMuConfig.ps1 -o scripts\MuMuConfig.ps1 && RestoreMuMuConfig.bat"
```

Restore replaces managed files with their first backups. Later edits to those files are lost. To undo Android changes, restore your instance backup.

</details>

---

## 📦 What's bundled

Option A downloads [Magisk Kitsune](Tools/app-release.apk) and the installer. The [full ZIP](https://github.com/Jordan231111/mumu-magisk-1click/archive/refs/heads/main.zip) also includes the [optional tools](Tools/).

🎬 Older guides · [Root & Play Store](https://www.youtube.com/watch?v=bBj8CE55lpk) · [Modules](https://www.youtube.com/watch?v=XGNkyvmAckE)

## 🆘 Need help?

[Join the Telegram group](https://t.me/+6EreKfc983UzMjgx) · [Report an issue](https://github.com/Jordan231111/mumu-magisk-1click/issues) · [❤️ Support the project](https://ko-fi.com/yejordan)

## 🙏 Credits

- [Magisk Kitsune](https://github.com/Jordan231111/KitsuneMagisk/releases/tag/v31.0-25fa2159) · [Magisk (upstream)](https://github.com/topjohnwu/Magisk)
- [Vector](https://github.com/JingMatrix/Vector) (successor to LSPosed) · [Hide My Applist (HMA-OSS)](https://github.com/frknkrc44/HMA-OSS) · [CorePatch](https://github.com/LSPosed/CorePatch)
- [MuMu Player](https://www.mumuplayer.com/)

## 📄 License

[CC BY-NC-ND 4.0](LICENSE.md) · For educational and development use.
