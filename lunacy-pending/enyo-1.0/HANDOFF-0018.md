# Handoff to Lunacy: Enyo patch 0018-password-input-reveal

For the agent working in `../Lunacy`. Written 2026-12-04 from the webOS CE / SDK side.

## What it is

LuneOS added an opt-in Show/Hide control to `enyo.PasswordInput`
([webOS-ports/enyo-1.0@4efd9b9](https://github.com/webOS-ports/enyo-1.0/commit/4efd9b9332a7cd00319b23ddf5adbc427d07c417),
Herrie, 2026-12-03) and asked us to take it. `{kind: "PasswordInput", revealable: true}` puts a
"Show"/"Hide" label at the right end of the field. A tap switches the `<input>` between `password`
and `text` on the node, without re-rendering, and the focus and text stay as they were. The
field re-masks when its value is set to `""`, when it is hidden and when `revealable` is
switched off. A disabled field can be masked but not revealed. A PasswordInput now holds
autocorrect, spell checking and word completion off, and capitals lowercase, whatever the app
asks for. While revealed it also sets `autocomplete="off"`. The feature is off by default.

`0018-password-input-reveal.patch` (this folder) is that commit made as a patch in Lunacy's
series:

- It applies with `--fuzz=0` after 0001–0017, against the TouchPad's tree. It was checked by
  running `update-frameworks.sh` against Lunacy b6910e8.
- It covers both copies. `source/palm/controls/input/PasswordInput.js`, a new
  `source/palm/themes/Onyx/css/PasswordInput.css` and its `depends.js` entry are LuneOS's,
  unchanged apart from a "Lunacy (patch 0018)" note. In `build/enyo-build.js` the old
  PasswordInput kind is **replaced in place** with the same code; it is not appended as an
  override at the end. In `build/enyo-build.css` the rule goes in before ToolInput's.
- It turns the control on in the libraries' sign-in fields, as LuneOS did:
  - `lib/wifi/wifi.js`
  - `lib/accounts/source/credentials.js`
  - `lib/authlib/source/SetPasswordDialog.js`
  - `lib/captiveportal/CaptivePortalControl.js`
- It adds something LuneOS's commit didn't have: "Show" and "Hide" in the framework's string
  tables, in both `source/resources` and `build/resources`:
  - de: Anzeigen / Ausblenden
  - es: Mostrar / Ocultar
  - fr: Afficher / Masquer
  - it: Mostra / Nascondi

LuneOS's `tests/password-input` suite isn't in the patch, because it depends on their
`tests/caret` harness. `0018-check.html` (this folder) is a self-checking page that replaces it.
It runs 29 checks, and they pass from the build and from source (`?debug=1`) in headless
Chromium. Unpatched Enyo fails it.

## What to do in Lunacy

1. **Take the patch into the series.**
   - Copy `0018-password-input-reveal.patch` to `LunaRuntimes/enyo-1.0/patches/`, or regenerate
     it with `tools/make-enyo-patch.sh`.
   - If you regenerate it in your usual form (the build half as an appended override), keep the
     same name.
   - Either way, add an entry to `LunaRuntimes/enyo-1.0/CHANGES.md` as rule 4 asks. Credit
     LuneOS's commit and list the files.
2. **Check it on a device. This is the part nobody has done.** Check on at least one Android
   device, with Gboard and with whatever keyboard the device ships:
   - Tap Show and Hide in a revealable field (the Accounts sign-in is the easy one) with the
     keyboard up. The keyboard should stay up, and the text and caret should stay.
   - **While revealed, the IME must not learn or suggest the password.** Masked, Chrome tells the
     IME the field is a password field, and Gboard neither learns nor suggests. Revealed, the
     field is `type="text"`, and the only things holding the IME off are `autocorrect="off"`,
     `spellcheck="false"` and `autocomplete="off"`. Type a made-up word while revealed, then type
     its first letters in a normal text field elsewhere. If Gboard offers it, the patch leaks
     passwords into the keyboard's dictionary on Lunacy. Report that to LuneOS rather than
     shipping it.
   - Check the label's hit area at a high pixel ratio. It is padding-left 8px plus the text.
3. **Regenerate the SDK.** Run `../webos-sdk-redux/update-frameworks.sh`. It will say Lunacy now
   carries 0018 and tell you to delete the pending copy. Then:
   - Delete this folder's three files, and the folder if it is empty.
   - Remove the "Pending now" sentence from the SDK's `FRAMEWORKS.md`.
   - Commit in the SDK.

   If your 0018 differs from this one (for example, the override form), the SDK's tree will
   change with it. That is expected.

## What it doesn't touch

webOS CE (the TouchPad image) doesn't take this until its next release. The SDK doc says so
("Not on the TouchPad yet"). Don't change anything in `../webos-doctor-ce` for it.
