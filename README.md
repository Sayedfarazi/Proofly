# <img src="Designs/Proofly-AppIcon.png" alt="" width="56" height="56" align="absmiddle">&nbsp;Proofly

Proofly is a macOS app that proofreads and rewrites selected text where you’re writing. Press a shortcut, review the suggestion beside your draft, then choose whether to apply it.

**Proofly** offers Apple Intelligence and downloadable models. Both engines process your text on your Mac once their models are ready.

[View releases](https://github.com/Sayedfarazi/Proofly/releases) · [Build Proofly on your Mac](#build-from-source)

## Install and try it

1. On an Apple silicon Mac running macOS 15.1 or later, unzip the release, move **Proofly.app** to **Applications**, and open it.
2. In **System Settings → Privacy & Security → Accessibility**, enable **Proofly**. If macOS lists a previous copy, open Proofly Settings and expand **Already enabled in System Settings?** to locate the running copy.
3. Select a sentence in your editor and use one of the keyboard shortcuts below to review it.

The GitHub download uses an ad hoc signature and has no Apple notarization. macOS may ask you to approve the app before it opens. [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445)

At first launch, a fresh installation downloads **CoEdIT-XL** (2.34 GB, licensed for noncommercial use), including when Apple Intelligence is selected. The other independent models are optional.

## Build from source

On an Apple silicon Mac with Xcode 26 or later, run this command in Terminal from the project folder.

```sh
bash Scripts/build-app.sh -
```

The first build downloads the pinned llama.cpp framework. The script signs the app locally and prints the path to **Proofly.app**. Move it to **Applications** and enable Accessibility as described above.

## Keyboard shortcuts

With text selected in your editor, use either default shortcut to open the floating review.

| Action | Default shortcut |
| --- | --- |
| Proofread | Control + Shift + Command + P |
| Rewrite | Control + Shift + Command + R |

To change a shortcut, open **Proofly Settings → Keyboard shortcuts**, click the shortcut beside **Proofread** or **Rewrite**, and press the new key combination.

## Review your text

### Proofread

Proofread underlines corrections. In this Slack example, the bubble suggests “Maya **sent**” and “the dates **were** wrong” while the original draft is still selected. A double underline marks a correction to text the author had already underlined.

<a href="docs/images/slack-proofread.png"><img src="docs/images/slack-proofread.png" alt="Proofread above a selected Slack draft, with sent and were underlined in the revision." width="360"></a>

<details>
<summary>See Proofread in Microsoft Teams</summary>

<a href="docs/images/teams-proofread.png"><img src="docs/images/teams-proofread.png" alt="Proofread beside a Teams draft, with underlined corrections and controls to replace, copy, or dismiss the revision." width="360"></a>

</details>

### Rewrite

Rewrite opens with a clean revision, as shown here in Microsoft Teams. Choose **Show changes** to underline the edits, then **Hide changes** to return to the clean view.

<a href="docs/images/teams-rewrite.png"><img src="docs/images/teams-rewrite.png" alt="Rewrite above a selected Teams draft. Show changes is available beside the revised text." width="360"></a>

<details>
<summary>See Rewrite with changes shown in Slack</summary>

<a href="docs/images/slack-rewrite.png"><img src="docs/images/slack-rewrite.png" alt="Rewrite in Slack with edited words underlined and the Hide changes control visible." width="360"></a>

</details>

Choose **Replace** to apply the suggestion. You can **Revert** or **Reapply** while the review is open. **Copy** copies the revision with the formatting available from the editor and leaves out Proofly’s review marks. Choose **Done** or click outside the bubble to dismiss it.

Select up to 6,000 UTF-8 bytes in a field that shares its selection through macOS Accessibility. In supported chat drafts, Proofly can replace plain single-line selections. For multiline selections, mentions, or mixed formatting, use **Copy**. Password fields are excluded.

## Choose a writing engine

Open **Proofly Settings → Writing engine**. By default, new installations use Apple Intelligence on macOS 26 or later and the independent engine on earlier supported versions. Upgrades keep your saved engine. The floating review names the engine that produced the suggestion.

**Apple Intelligence** uses Apple’s on-device model. Once macOS finishes preparing the model, Proofread and Rewrite work offline. Choose **Open Side-by-Side Review…** in Proofly’s Apple Intelligence menu to compare a selection with its revision, or open it from Settings to enter text directly. **Open Apple Writing Tools…** opens the classic macOS interface in supported editors. [Apple’s model documentation](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel)

**Independent model** runs downloaded weights locally through the bundled llama.cpp runtime. Choose a model in the **Offline model** picker. Expand **Manage Models** to download or delete models individually. The screenshot shows all three installed.

<a href="docs/images/independent-model-settings.png"><img src="docs/images/independent-model-settings.png" alt="Independent model settings with CoEdIT-XL selected and Manage Models expanded to show both CoEdIT models and Gemma." width="360"></a>

| Independent model | Download | Availability |
| --- | ---: | --- |
| CoEdIT-XL [Grammarly] | 2.34 GB | First-launch download, noncommercial use |
| CoEdIT-XXL [Grammarly] | 11.83 GB | Optional, noncommercial use |
| Gemma 4 31B [Google DeepMind] | 18.32 GB | Optional |

CoEdIT specializes in English editing. Proofly processes long selections sentence by sentence. If a sentence exceeds CoEdIT’s 512-token input or contains a character its tokenizer cannot represent, choose a shorter selection or another model.

- **Switch models.** Choose another model in the picker. While it downloads, Proofly can use an installed model and shows its name in Settings.
- **Update a model.** Proofly automatically checks the selected model when the independent engine starts or you switch back to it. For the selected installed model, use **Check for Model Updates**, then **Install Model Update** to download and verify a new revision. **Restore Previous Version** appears when a previous revision is available.
- **Delete a model.** Choose **Delete…** beside its name to remove its files, including saved revisions. Proofly remembers your choice until you choose **Download**. macOS manages the Apple Intelligence model separately.
- **Manage earlier downloads.** An upgrade keeps a supported model selection. If you previously selected Qwen3.5 27B, Gemma E4B, or Gemma 26B A4B, the picker moves to CoEdIT-XL. You can remove the older files under **Manage Models → Previous download**.

## Uninstall and reinstall

Double-click **Uninstall Proofly.command** in the extracted release folder, then confirm. The uninstaller moves the app, model downloads, and caches to the Trash and clears Proofly’s settings. Empty the Trash to reclaim the space. Dragging just the app to the Trash leaves the downloaded models in your Library.

## CLI

Use Proofly from Terminal or a shell script. The CLI reads UTF-8 text from standard input and writes the revision to standard output. These examples proofread a sentence and rewrite a file named `draft.txt` using the app installed in Applications.

```sh
proofly=/Applications/Proofly.app/Contents/MacOS/Proofly
printf '%s\n' 'The dates was wrong.' | "$proofly" --process-text proofread
"$proofly" --process-text rewrite --engine local < draft.txt
```

The CLI uses your saved writing engine by default. To choose an engine for one command, pass `--engine apple` for Apple Intelligence or `--engine local` for an installed independent model. To use a specific supported GGUF file, pass `--engine local --model /path/to/model.gguf`. Proofly Settings shows the menu bar app’s Accessibility status.

## Privacy

Proofly’s Proofread and Rewrite tools process your text on your Mac using Apple’s on-device model or a downloaded independent model. Proofly doesn’t save a history of your text or ask for an account or API key.

## Credits and licenses

- **Grammarly** published CoEdIT-XL and CoEdIT-XXL, developed by Vipul Raheja, Dhruv Kumar, Ryan Koo, and Dongyeop Kang. **nvhf** provides the XL Q6_K GGUF conversion, and **Sarrusha** provides the XXL Q8_0 conversion. The weights are licensed under Creative Commons Attribution-NonCommercial 4.0 International. [CoEdIT-XL model card](https://huggingface.co/grammarly/coedit-xl) · [XL GGUF](https://huggingface.co/nvhf/coedit-xl-Q6_K-GGUF) · [CoEdIT-XXL model card](https://huggingface.co/grammarly/coedit-xxl) · [XXL GGUF](https://huggingface.co/Sarrusha/coedit-xxl-Q8_0-GGUF) · [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/)
- **Google DeepMind** published Gemma 4 31B under Apache License 2.0. **Unsloth** provides the Q4_K_M conversion. [Gemma model card](https://huggingface.co/google/gemma-4-31B-it) · [Gemma GGUF](https://huggingface.co/unsloth/gemma-4-31B-it-GGUF) · [Bundled model notices](ThirdParty/Gemma-MODEL-NOTICE.txt)
- **The ggml authors and llama.cpp contributors** provide the MIT-licensed runtime for the independent models. [llama.cpp](https://github.com/ggml-org/llama.cpp) · [Runtime license](ThirdParty/llama.cpp-LICENSE)

Proofly is by Sayed Farazi. Its code, documentation, and artwork are covered by the [Proofly Personal Use License](LICENSE). Apple, Mac, macOS, and Apple Intelligence are trademarks of Apple Inc.
