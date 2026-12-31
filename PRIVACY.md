# Privacy

MacMiter runs locally. There are no app accounts, telemetry, crash uploads, advertising, or a cloud service. The application does not make network requests. GitHub is a separate service; its public issues are not a place to share private Mac data.

| Feature | What MacMiter uses | Where it stays |
|---|---|---|
| Window switching and placement | With Accessibility permission: app and window identifiers, titles, positions and sizes | The current session unless you include titles when saving a layout. Window contents are not read through Accessibility |
| Window previews | With optional Screen Recording permission: an image of the selected window on demand | A short-lived memory cache, not screenshots on disk. Titles and icons work without Screen Recording |
| Clipboard History | Text copied while history is enabled. Recognized concealed or sensitive pasteboard types are skipped; unmarked secrets are **not** reliably detectable | Memory by default. If you enable **Save clipboard history between launches**, text is saved as local JSON; MacMiter doesn’t encrypt that file |
| Saved layouts and preferences | Shortcut overrides, snap settings and workspace geometry. Workspace title matching is optional and off by default when saving a layout | Local files in `~/Library/Application Support/MacMiter/` |
| Settings Backup | Allowlisted shortcut overrides, snap geometry and templates | The file you choose. It does not include clipboard data, saved workspaces, window titles or display identifiers. User-authored template names may be included, so review them before sharing |

## Your controls

- MacMiter starts quietly. **Set Up Window Permissions…** in the menu bar opens its Permissions pane when Accessibility is unavailable. Only request Screen Recording if you want thumbnails. You can revoke either permission in System Settings. On macOS 27.3 and later the window-control permission is listed under **System & App Protection Override**, where you add MacMiter with + yourself. macOS then shows five warnings that are the same for every app. MacMiter uses this access only to list, focus, move, resize and close windows and to notice modifier keys and pointer position for window actions. It does not read what you type, your messages, mail, photos or browsing history, or window contents, and it makes no network requests. You can choose **Choose Apps** instead to limit which apps MacMiter may control.
- In **Clipboard History**, pause capture or choose **Ignore Next Observed Copy** before copying sensitive text, or turn off the module entirely. Opting in to disk storage saves the current history between launches. Existing explicit on/off settings remain in effect after an update.
- **Clear All Including Pins…** removes MacMiter’s in-memory history and requests deletion of its local history and recovery files. It does not overwrite the live system clipboard or securely erase backup copies. An older history file made before the opt-in default is not automatically loaded or deleted if no explicit preference exists. Use **Clear All Including Pins…** to remove it.
- If reporting a bug, redact clipboard text, document names, window titles, screenshots, and saved configuration files. Use the [private security reporting route](SECURITY.md) for security or privacy vulnerabilities.
