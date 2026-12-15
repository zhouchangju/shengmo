# Shengmo · 声墨

[简体中文](README.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [MIT](LICENSE)

Shengmo is a native macOS input method for Chinese and English dictation. Hold a shortcut to speak. Partial words appear at the caret and can change as you speak. Release the shortcut to commit the sentence. If Shengmo switched keyboards for you, it returns to your previous keyboard.

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/dictation.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/dictation-dark.gif">
  <img src="docs/images/dictation-light.gif" width="760" alt="The native editor corrects a partial phrase to GitHub Actions and commits the sentence.">
</picture>

The demo uses synthetic recognition events in the built-in editor. It shows how text changes, not recognition speed or accuracy.

## Build and install

This is a **0.3.0-beta.2** source preview. The interface is in Simplified Chinese. Build on macOS 13 or later with Swift 5.10 or later and the macOS SDK. Local builds use ad hoc signing. There is no Developer ID signature or Apple notarization.

1. Open a terminal at the project root. If upgrading, save your draft, select your usual keyboard and quit Shengmo from the menu bar.
2. Build, check and install.

   ```bash
   ./scripts/build.sh
   ./scripts/doctor.sh --offline
   ./scripts/install.sh
   ```

3. In System Settings, open **Keyboard → Text Input → Edit → + → Chinese, Simplified**. Add **声墨**. The app lives in `~/Library/Input Methods/Shengmo.app`.
4. In **快捷键与权限** (Shortcuts and Permissions), allow microphone access. Apple on-device recognition also needs Speech Recognition permission and a supported language.
5. Try **听写** (Dictation) in the app first. Then test in a disposable document with a visible caret.

## Shortcuts

| Action | Default |
| --- | --- |
| Hold to talk, release to commit | Control + Option + Space |
| Start or stop continuous dictation | Control + Option + Shift + Space |
| Cancel | Esc |

Finish any existing keyboard composition first. Moving focus may cancel the session. Some hosts omit selection information, so avoid dictating over important selected text. [Troubleshooting in Chinese](docs/troubleshooting.md) covers known limitations.

## Choose an engine

Open **识别引擎** (Recognition Engine). New installations default to Apple on-device recognition. Cloud providers are opt-in. Supply your own Alibaba Cloud Model Studio key for Qwen or Fun-ASR, or a separate Volcengine key for Doubao. Keys are stored in macOS Keychain. Usage charges may apply.

After restarting Shengmo or waking the Mac, select your usual keyboard. Open **识别引擎** and click **授权使用已存密钥** to unlock a saved key. Approve the macOS prompt there. Return to your text field and press the shortcut again. The shortcut never opens Keychain or starts recording while the key is locked. Apple on-device recognition skips this step.

Cloud dictation sends audio to the selected provider. Vocabulary sharing is **off by default**, including on upgrade from a version without that setting. The switch **向云端发送词典** controls vocabulary hints and the Fun-ASR vocabulary ID across cloud engines. It does not disable audio transmission. Local text replacements continue to work. Use Apple on-device mode to keep recognition on the Mac.

## Remove Shengmo

Save your draft. If you also want to remove credentials, delete them in the engine settings before quitting. Switch to another keyboard, quit Shengmo, then run `./scripts/uninstall.sh`. Preferences are retained.

## Contribute

Run `swift test --jobs 3` and the offline checks above. Use fictional examples for reports. Never post credentials, voice recordings or private transcripts. Report security issues [privately](SECURITY.md#reporting-in-english). See the [project license](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md).
