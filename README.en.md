# Shunshou Pinyin 0.2.19

[简体中文](README.md) · [English](README.en.md)

Shunshou Pinyin is an offline Simplified Chinese input method for macOS. It ranks candidates using dictionary frequencies, preceding words, and the selections you make. The system input method and the practice editor share a local dictionary.

## Download and install

1. [Download the v0.2.19 installer](https://github.com/MichaelHong/shunshou-pinyin/releases/download/v0.2.19/Shunshou-Pinyin-0.2.19-macOS.pkg?download=1) and double-click it. **If macOS says it cannot verify the package**, confirm that it came from this project's GitHub release. Go to **System Settings → Privacy & Security**, scroll to **Security**, select **Open Anyway** for the package, and confirm the prompt. [Release page](https://github.com/MichaelHong/shunshou-pinyin/releases/tag/v0.2.19) · [Apple installation guidance](https://support.apple.com/en-us/102445)
2. Install the package for the current user. In Finder, open `~/Applications` and launch **顺手拼音**.
3. Click **添加到 macOS** (Add to macOS), then select **顺手拼音** from the input menu. If the input source is missing from the menu, open **System Settings → Keyboard → Input Sources → Edit** and add it under Simplified Chinese.

The package supports macOS 13 or later on Apple silicon and Intel Macs. The interface is in Simplified Chinese. This test build uses ad hoc app signatures and the installer has yet to receive Apple Developer ID signing and notarization.

## Update reminders

Shunshou Pinyin checks GitHub in the background about once a day while you use the system input method. When a newer version with a macOS installer is available, a reminder appears once in the upper-right corner of the screen. Select **下载安装包** (Download Installer) to start the download and see its progress. When it finishes, select **在 Finder 中显示** (Show in Finder), then double-click the package to install it. Select **发布说明** (Release Notes) to see what changed.

Select **检查更新…** (Check for Updates) in the input source menu or the app menu to check immediately. Toggle **自动检查更新** (Automatically Check for Updates) in the app menu to turn off background checks. The check only reads public release information. Your keystrokes, text, and personal dictionary stay on your Mac. On 0.2.18, the update reminder opens the release page. Use the download link at the top of that page to upgrade.

To notify users, publish a GitHub Release with the tag `vX.Y.Z` and include the installer asset `Shunshou-Pinyin-X.Y.Z-macOS.pkg`. Published prereleases also qualify. [GitHub Releases](https://github.com/MichaelHong/shunshou-pinyin/releases)

## Typing experience

Tap and release either Shift key to switch between Chinese and English. A brief **中** (Chinese) or **英** (English) indicator appears near the caret.

Full-pinyin sentence ranking gives more weight to recognizable words and common neighboring characters. Type `daxuekaoshi` to try the first candidate **大学考试** (university exam). The bundled dictionary contains 253,557 offline entries, including vocabulary for customer support, shipping, store operations, business reporting, and watches.

## Typing and learning

- Type full pinyin, initials, or a mix of both. For example, `xiaoshoubaogao`, `xsbg`, and `xsbaogao` can all suggest **销售报告** (sales report).
- Use spelling suggestions when a prompt appears. For example, `pingying` can suggest `pinyin` (**拼音**) and `xiexiee` can suggest `xiexie` (**谢谢**). Option-Y accepts the suggested spelling and Option-N keeps what you typed.
- Press Tab during composition to select characters one at a time. With learning enabled, the input method can remember the completed phrase and suggest it the next time you type the same pinyin.
- Open **个人词库** (Personal Dictionary) to add names, phrases, and shortcuts. Each dictionary can learn separately. You can pause learning or remove individual entries there.
- To use the in-app practice editor, first switch macOS to ABC or another English input source.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| Tap Shift | Switch between Chinese and English input |
| Space | Commit the highlighted candidate |
| 1–5 | Select a candidate on the current page |
| Left / Right | Move the highlight |
| Up / Down | Change candidate pages |
| Option-1–5 | Select a follow-up suggestion |
| Return | Commit the original pinyin |
| Esc | Cancel the composition |
| Apostrophe | Set a syllable boundary, as in `xi'an` |

## Local data and diagnostics

Personal dictionaries are stored in `~/Library/Application Support/Shunshou Pinyin/`. Typing, candidate ranking, and learning run locally. The **输入诊断** (Input Diagnostics) screen lets you opt into a 20-minute session that summarizes candidate positions, paging, edits, cancellations, and timing. The report contains aggregate measurements and is stored on your Mac.

## Build and test

Install the macOS Command Line Tools, then run these commands from the repository root.

```sh
./build.sh
./test.sh
```

The universal application is written to `build/顺手拼音.app`. The tests cover candidate ranking, pinyin segmentation, keyboard actions, learning, and persistent dictionaries.

## Dictionary credits

The base dictionary comes from [Rime Pinyin Simp](https://github.com/rime/rime-pinyin-simp) under Apache 2.0 at commit `0c6861ef7420ee780270ca6d993d18d4101049d0`. The extended and e-commerce dictionaries include adapted entries from [Wanxiang Pinyin](https://github.com/amzxyz/rime-wanxiang-data) under CC BY 4.0, alongside project-maintained vocabulary. Source details and license texts are included in [Resources](Resources/).
