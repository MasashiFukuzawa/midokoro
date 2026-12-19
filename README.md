# Midokoro

Mark up a screenshot so people see what matters. For macOS.

**Offline by design. No network permissions or telemetry.**

*Midokoro* (見どころ) is Japanese for "the part worth seeing".

## Install

```bash
git clone https://github.com/MasashiFukuzawa/midokoro.git && ./midokoro/install.sh
```

Requires macOS 15 or later and the Command Line Tools with Swift 6.2 or later (`xcode-select --install`).

- Update: `git pull && ./install.sh`
- Uninstall: move `~/Applications/Midokoro.app` to the Trash

## Usage

| | |
|---|---|
| Open an image | `⌘V`, drop it, or `⌘O` |
| Draw | `1` frame, `2` arrow, `3` text, `4` mosaic, `5` fill |
| Edit | Click a mark and drag it. Double-click text to edit |
| Resize | Drag a handle. Frame and arrow lines get thicker as they grow |
| Delete or undo | `delete`, `⌘Z` |
| Copy the image | `⌘⇧C` |
| Hand over as a file | Drag the `Drag me` tab |
| Save | `⌘S` |

**Use fill for anything sensitive.** Text under a mosaic can sometimes be guessed.

## Notes

- The original image is never changed, and its metadata is left out of exports.
- Dragged images are kept for 24 hours, then deleted at the next launch.
- Direct file imports reject network drives and cloud images that aren't downloaded.
- Other apps and macOS may use their own network connections when you transfer or save images.
- Turn off Handoff in macOS if you don't want to paste from your other devices.

## License

[MIT](LICENSE)
