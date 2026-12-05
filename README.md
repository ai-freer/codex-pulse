# Codex Pulse

English · [简体中文](README.zh-CN.md)

Codex Pulse is a small, unofficial macOS overlay for the Codex desktop app. The strip shows reply speed, context use, and prompt-cache hit rate. Click it for a details card with bar charts: current context (new, cache write, cached, left), turn latency, step and turn output (thinking vs. text), session input and output totals, and usage limits with reset countdowns.

## Preview

Click the strip for an overview, select **Details** for the full breakdown, then click the strip again to return to its default compact state.

| Overview | Full details | Compact strip (default) |
| :---: | :---: | :---: |
| <img src="preview-overview.png" width="292" alt="Overview of reply speed, context, cache, and usage limits"> | <img src="preview-details.png" width="292" alt="Full breakdown of latency, token counts, and session totals"> | <img src="preview-compact.png" width="225" alt="Single-line strip showing reply speed, context use, and cache hit rate"> |

*Shown with sample data.*

## Install

On macOS 14 or later, download the universal **.pkg** from [GitHub Releases](https://github.com/ai-freer/codex-pulse/releases/latest). Double-click it and follow Installer. It installs Pulse and sets up automatic launch for the current user. Open Codex to see the overlay. The package includes binaries for Apple silicon and Intel and requires no developer tools.

The v0.2.0 installer is unsigned and has not been notarized by Apple. Gatekeeper may ask for approval on first install. [Apple’s guide to opening downloaded software](https://support.apple.com/en-us/102445)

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

To update a package installation, run the newer release package. From a source clone, run `git pull && ./install.sh` to update, or `./install.sh --uninstall` to stop the installed launcher and remove the app and login item. Uninstall preserves Pulse preferences.

## Use the overlay

- Click the strip to toggle details. The interface uses English.
- Drag it to a fixed screen position. Click **↘** to snap it to the lower-right corner of the Codex window and resume automatic alignment. Automatic mode checks position about every five minutes while Codex is active.
- **tok/s** estimates the generation speed of the latest completed reply. **Ctx** uses the latest request's input tokens and context window. **Cache** is the session's cumulative cached-input share. Missing metrics show **—**.
- **Waiting** means Pulse cannot identify the current chat. Open the overview for recovery instructions if the Codex navigation log is missing. Otherwise, switch between chats in a single Codex window to refresh the selection. **Side** with blank metrics means a split chat could not be matched uniquely.

## Local data and development

Pulse reads Codex's local navigation logs, session index, and JSONL records. Metrics stay on your Mac. The overlay stops polling when Codex is in the background. Releases of Codex can change its internal log or database format and affect chat detection.

To run a development build directly, use `./build.sh` and `open -g "build/Codex Pulse.app"`. The app icon is drawn by `Icon/make.swift`; run `swift Icon/make.swift` from the project folder to regenerate `AppIcon.icns`.

## License

Codex Pulse is licensed under the [MIT License](LICENSE).
