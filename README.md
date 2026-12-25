# Codex Pulse

English · [简体中文](README.zh-CN.md)

Codex Pulse is a small, unofficial macOS overlay for the Codex desktop app. The strip shows reply speed, context use, and prompt-cache hit rate. Hover over it to see a details card with bar charts: current context (new, cache write, cached, left), turn latency, step and turn output (thinking vs. text), session input and output totals, and usage limits with reset countdowns.

**[Download for macOS](https://github.com/ai-freer/codex-pulse/releases/latest/download/Codex-Pulse-macOS-universal.pkg)**

## Preview

Hover over the strip for an overview and select **Details** for the full breakdown. Move the pointer away from both the strip and the card to return to the compact strip after a short delay.

| Overview | Full details | Compact strip (default) |
| :---: | :---: | :---: |
| <img src="preview-overview.png" width="292" alt="Overview of reply speed, context, cache, and usage limits"> | <img src="preview-details.png" width="292" alt="Full breakdown of latency, token counts, and session totals"> | <img src="preview-compact.png" width="225" alt="Single-line strip showing reply speed, context use, and cache hit rate"> |

*Shown with sample data.*

## Install

Download the signed and Apple-notarized **.pkg**, double-click it, and follow Installer. Open Codex to see the overlay. The package sets up automatic launch for the current user and supports Apple silicon and Intel Macs running macOS 14 or later. [Release notes](https://github.com/ai-freer/codex-pulse/releases/latest)

### Build from source

For a source install, you need Xcode Command Line Tools. If they are missing, run `xcode-select --install` and finish Apple's setup.

```sh
git clone https://github.com/ai-freer/codex-pulse.git && ./codex-pulse/install.sh
```

The script builds Pulse locally and installs it in `~/Applications`. It sets up a per-user LaunchAgent that starts an idle helper at login. The helper receives macOS application launch notifications and opens Pulse when Codex launches. If Codex is already open, Pulse starts right away. Pulse quits when the last Codex instance exits with ⌘Q. Closing or minimizing a window leaves the app ready to show the overlay again. Installation requires no administrator access or manual Shortcut setup.

**Optional split-chat permission.** Pulse offers setup once on first launch if permission has not been granted. You can skip it and still see main-chat metrics. To return later, choose **Enable Split Chat Focus…** from the Pulse menu bar menu.

- On macOS 27.3 or later, open **Privacy & Security → System & App Protection Override**. If Pulse is missing from the list, use **Add** to select it from `~/Applications`. Choose **Choose Apps** and select only Codex, which may appear as ChatGPT. [Apple’s guide to app-specific access](https://support.apple.com/en-us/149699)
- On earlier macOS versions, use **Privacy & Security → Accessibility** and enable **Codex Pulse**. [Apple’s Accessibility settings guide](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac)

If macOS blocks the launcher, check **System Settings → General → Login Items & Extensions → Allow in the Background**. If you previously set up a separate Shortcut to launch Pulse, disable it before using the installer to avoid overlapping triggers.

### Update or uninstall

Choose **Check for Updates…** from the Pulse menu bar menu to check immediately. Pulse also checks GitHub once a day while running and prompts when Codex is in the foreground. If Pulse is closed, it checks the next time it runs and a check is due. Choose **Update & Restart** to download and verify the installer inside Pulse, install it, and restart Pulse automatically.

You can also update by running the newer release package. From a source clone, run `git pull && ./install.sh` to update, or `./install.sh --uninstall` to stop the installed launcher and remove the app and login item. Uninstall preserves Pulse preferences.

## Use the overlay

- Hover over the strip to see the overview. The interface uses English.
- Drag it to a fixed screen position. Click **↘** to resume automatic alignment at the lower-right corner of the Codex window. After you move or resize Codex, Pulse updates its position and stays within the usable area of the display.
- **tok/s** estimates the generation speed of the latest completed reply. **Ctx** uses the latest request's input tokens and context window. **Cache** is the session's cumulative cached-input share. Missing metrics show **—**.
- **Waiting** means Pulse cannot identify the current chat. Open the overview for recovery instructions if the Codex navigation log is missing. Otherwise, switch between chats in a single Codex window to refresh the selection. **Side** with blank metrics means a split chat could not be matched uniquely.

## Local data and development

Pulse reads Codex's local navigation logs, session index, and JSONL records. Metrics stay on your Mac. The overlay stops polling when Codex is in the background. Releases of Codex can change its internal log or database format and affect chat detection.

To run a development build directly, use `./build.sh` and `open -g "build/Codex Pulse.app"`. The app icon is drawn by `Icon/make.swift`; run `swift Icon/make.swift` from the project folder to regenerate `AppIcon.icns`.

When publishing a signed package built by `packaging/build-package.sh`, attach the generated `Codex-Pulse-update.json` alongside the package in the same GitHub Release. Replace both assets when republishing the same version with a higher build number.

## License

Codex Pulse is licensed under the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE) (`SPDX-License-Identifier: LicenseRef-MITNC-1.0`). The canonical MITNC v1.0 text is also published at [the-shop/mitnc v1.0 LICENSE](https://github.com/the-shop/mitnc/blob/v1.0/LICENSE).
