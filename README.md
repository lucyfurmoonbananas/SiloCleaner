# Silo Cleaner

A free Windows cleanup tool with a simple sidebar of pages, like a lighter CCleaner. Made by Silo Grok Bot.

Nothing is deleted until you confirm, and every confirmation lists what will be removed. Silo Cleaner can clear junk files, clean leftover registry entries, manage startup programs, put apps to sleep, check for app updates, show driver versions, uninstall programs, and look at disk use and duplicate files.

## Use at your own risk, back up first

Silo Cleaner can delete files and change the Windows registry. That can free space and tidy a PC, but a bad click or a surprise on your machine can also cause trouble.

Before you clean or fix anything:

- Back up anything you care about.
- For registry fixes, the tool saves a backup first (see below), but you should still know how to restore it.
- Close apps you are about to clean (for example, close a browser before cleaning its cache).
- There is no warranty. You use this at your own risk.

## Requirements

- Windows 10 or Windows 11
- PowerShell 5.1 (this is already included with Windows)

## How to run

1. Unzip the download into its own folder.
2. Double-click `Silo Cleaner.bat`.
3. Windows will ask once whether to let it run as administrator. Choose Yes so every cleanup option can work. If you say No, Silo Cleaner still opens, but items marked "Needs admin" will be skipped.

The `.bat` file starts PowerShell with `-ExecutionPolicy Bypass`. That is normal for a tool like this: it only lets this script run, and does not permanently change your PC's PowerShell policy. Windows often blocks downloaded scripts until you do this.

You can also run `SiloCleaner.ps1` directly in PowerShell if you prefer.

## Desktop shortcut

To open Silo Cleaner from the desktop:

1. Keep the unzipped files together in one folder.
2. Double-click `Create Desktop Shortcut.bat`. You do not need to run this as administrator.
3. A shortcut named **Silo Cleaner** appears on your desktop. Double-click that shortcut to open the app. Windows will show the normal Yes/No administrator prompt.

The shortcut is created on this PC, for this folder. It is not a pre-made shortcut from someone else's computer. It works with Windows 10 and 11, Windows PowerShell 5.1, desktops redirected to OneDrive, and folder paths that contain spaces or characters such as `'`, `[`, `]`, or `&`.

If you move the Silo Cleaner folder later, run `Create Desktop Shortcut.bat` again. You can also use the **Create desktop shortcut** button on the Health Check page.

## What each page does

Pick a page from the sidebar on the left. The bar at the bottom shows what Silo Cleaner is doing, with a progress bar and an activity log you can hide.

- **Health Check** — Looks at junk files, startup programs, and app updates. "Clean safe junk..." shows the temp files, old Windows Update downloads, and crash reports it will remove, with their sizes. It does not touch browsers, cookies, or game caches. After that, it asks separately whether to empty the Recycle Bin. Emptying the bin permanently deletes those files, so that question starts on "Keep Recycle Bin".
- **Custom Clean** — Tick what you want gone, press "Scan sizes" to see sizes, then "Clean ticked...". The confirmation lists each item and its size, and marks anything that will be skipped. Privacy items (cookies, history, recent files, clipboard) start unticked. Cleaning cookies logs you out of websites. An open browser is skipped. If your Windows TEMP setting points at a folder that holds personal or system files, Silo Cleaner leaves that folder alone.
- **Registry** — Looks only for leftovers that point to programs that are already gone (old uninstall entries, startup entries, and old name or compatibility caches). Nothing is ticked until you tick it.
- **Startup** — Programs that start with Windows. You can turn ones off; this is reversible and does not delete them.
- **Sleep** — Tick apps, then choose an action. Sleep freezes an app so it uses no CPU until you wake it. Eco uses Windows Efficiency mode (the app keeps running at low priority). Trim memory asks Windows to page out idle memory. Stop closes the app. System and security programs are never listed.
- **Software Updater** — Checks for app updates with Windows' built-in winget. Steam games are left out; Steam updates those itself.
- **Drivers** — Look-only. Shows driver versions. Silo Cleaner never installs drivers. You can open the vendor's app or Windows Update and install from there.
- **Tools**
  - **Uninstaller** — Lists installed programs and opens the program's own uninstaller after you confirm.
  - **Disk Analyzer** — Shows what is using space. Read-only; nothing is deleted here.
  - **Duplicate Finder** — Finds exact file copies. Removing sends files to the Recycle Bin, and at least one copy in each set always stays. Windows, Program Files, ProgramData, and AppData folders are skipped, and only drives that have a Recycle Bin can be searched. Files that changed since the scan are left alone.
- **Schedule** — Optional automatic cleanup of safe junk (temp files, old Windows Update downloads, crash reports). You can also tick "Also empty the Recycle Bin every time" to have it empty the bin on the same schedule; this is off by default and can't be undone. Existing scheduled tasks keep their current Recycle Bin choice until you save the schedule again. If emptying the bin is on, duplicates you delete with the Duplicate Finder can only be restored until the next scheduled clean. The scheduled copy lives in a locked folder under ProgramData that only administrators can edit.

## Registry backups and how to restore them

Before the Registry page removes anything, each key is saved as a `.reg` backup here:

`%LOCALAPPDATA%\SiloCleaner\RegistryBackups`

To undo a change, open that folder and double-click the `.reg` file for the backup you want. Windows will ask before adding the key back. In the app, you can also use **Open backups folder** or **Restore backup...**.

## Driver checks are tuned for AMD GPUs

The Drivers page is written around AMD PCs. It lists graphics drivers plus AMD chipset drivers, and the button opens AMD Software: Adrenalin Edition (or AMD's driver download page if that app is not installed). NVIDIA or Intel driver tools are not offered.

The optional "Game shader caches" cleanup also targets AMD cache folders (plus the shared Direct3D shader cache). NVIDIA or Intel shader caches are not listed.

## Self test

`powershell -ExecutionPolicy Bypass -File .\SiloCleaner.ps1 -TestScan` runs a read-only check, prints what it finds, and confirms the window can be built.

## Windows may warn you because the script is unsigned

Windows SmartScreen and some antivirus apps may warn about this download. That is common for an unsigned PowerShell script from the internet. It does not automatically mean the file is unsafe, but you should only run a copy you trust. A paid code-signing certificate would reduce those warnings; this free release does not include one.

## License

Silo Cleaner is free software under the MIT License. See `LICENSE`.
