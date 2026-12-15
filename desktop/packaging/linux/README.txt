Inbox for Linux (x86_64)

Run it in place:
  ./inbox

Install it for your user (menu entry and icon):
  install -Dm755 inbox ~/.local/bin/inbox
  install -Dm644 inbox.desktop ~/.local/share/applications/inbox.desktop
  install -Dm644 inbox.png ~/.local/share/icons/hicolor/256x256/apps/inbox.png

~/.local/bin must be on your PATH. Inbox needs a working Vulkan driver,
Wayland or X11, fontconfig and libxkbcommon from your distribution.
To uninstall, delete those three files. Your accounts stay in ~/.config/Inbox.
