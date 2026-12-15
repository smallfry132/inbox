# Inbox for Windows and Linux

The Mac app's look and behaviour, written in Rust. The window is drawn with
[GPUI](https://github.com/zed-industries/gpui) through [gpui-kit](https://github.com/longbridge/gpui-kit),
laid out like [rustyfiles](https://github.com/gelenmedya/rustyfiles): the logic in one crate, the window in another.

```text
desktop/
├── crates/inbox-core   mail logic without a UI: the port of Sources/InboxCore, with tests
└── crates/inbox-app    the window: sidebar, list, reader, in the Mac's palette
```

## Build and run

Rust from [rustup.rs](https://rustup.rs), then in `desktop/`:

```sh
cargo run -p inbox-app        # opens Inbox (for now with made-up demo mail)
cargo test --workspace
```

Linux also needs GPUI's libraries (Ubuntu 24.04):

```sh
sudo apt install gcc g++ clang libfontconfig-dev libwayland-dev libwebkit2gtk-4.1-dev \
  libxkbcommon-x11-dev libx11-xcb-dev libssl-dev libzstd-dev libasound2-dev libvulkan1
```

Every push builds and tests it on Ubuntu and Windows (`.github/workflows/ci.yml`, job `desktop`);
the run's artifacts hold the built `inbox` and `inbox.exe`.

## Stages

1. The window in Inbox's look, demo mail, CI on Windows and Linux. ← here
2. Mail: accounts (app password, Microsoft sign-in), IMAP with IDLE, offline search, reading HTML safely, writing, drafts.
3. Codes, Screener, rules, Send Later, snooze, templates, the assistant interface.
4. Calendar over CalDAV and ICS.
5. Installers: Windows (MSI or Velopack), Linux (AppImage or Flatpak).
