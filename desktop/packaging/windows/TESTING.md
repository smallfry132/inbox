# Testing the Windows installer

Every release build checks two things in `.github/workflows/desktop-release.yml` before anything is
attached to a release:

1. **Only Windows' own DLLs.** `dumpbin /DEPENDENTS` on `inbox.exe` may list no Visual C++ runtime DLL
   (`VCRUNTIME*`, `MSVCP*`, `api-ms-win-crt-*`, `ucrtbase`), and every DLL it lists has to be in
   `System32`. Inbox 1.0.0 failed this: it imported `VCRUNTIME140.dll`, which a fresh Windows doesn't have.
   The C runtime is linked into `inbox.exe` (`+crt-static`, `desktop/.cargo/config.toml`).
2. **It starts.** The installer runs silently for the user; `inbox.exe` started from its folder and from
   the Start Menu shortcut has to keep a window for 20 seconds. The runner has no GPU, so this is
   software rendering. Screenshots of both starts are in the run's `windows-start` artifact.

The runner has the VC++ runtime installed, so check 2 alone wouldn't have caught 1.0.0; check 1 does.

## By hand, on a fresh Windows (before a release, or after changing the build)

Needs Windows 10 or 11 Pro/Enterprise with Windows Sandbox turned on.

1. Download `Inbox-Setup.exe` (the `windows` artifact of a manual run of *Desktop installers*, or the
   release), and put it in `C:\InboxTest` on the host.
2. Open `sandbox.wsb` (this folder). The sandbox has the network on, the virtual GPU off, and nothing
   installed: no VC++ runtime, no developer tools. Don't install anything else in it.
3. In the sandbox, copy `Desktop\InboxTest\Inbox-Setup.exe` to the Desktop and run it. Tick
   "Create a desktop shortcut". No administrator prompt should appear.
4. Leave "Launch Inbox" ticked on the last page and click Finish. Expected: the Inbox window
   (sidebar, list and reader) with "Add an account" open on it: an address field and Add Account.
   No system error, no console window. Leave it open for a minute: it must stay up.
5. Quit Inbox, then start it again from the desktop shortcut, and once more from the Start menu.
   Same result each time.
6. Type a made-up address (`test@example.com`) and click Add Account: the next sign-in step must
   open. Don't sign in with real credentials; close it.
7. Note the installer's SHA-256 (`Get-FileHash Inbox-Setup.exe`) and the result.

Closing the sandbox throws everything away.
