# Curtain Call · Installation and first run

[**↓ Download Dark-Carnival.zip**](https://github.com/int3re/dark-carnival-update/releases/latest/download/Dark-Carnival.zip) · [One-page visual guide](assets/install/start-en.png) · [Русский](INSTALL.ru.md)

**Already looking at a `dark_carnival` folder and a `dark_carnival.lua` file?** Copy **both** into `Umbrella\scripts`. Keep everything inside the folder where it is. [Skip to first run](#first-run)

## 1. Open the download

1. Download the [ready-to-install ZIP](https://github.com/int3re/dark-carnival-update/releases/latest/download/Dark-Carnival.zip). **Code → Download ZIP** gives you the project’s source files.
2. In Downloads, right-click `Dark-Carnival.zip` and choose **Extract All… → Extract**.
3. Open the extracted folder, then open `scripts`. You should see two entries.

![File Explorer showing the dark_carnival folder above the dark_carnival.lua file](assets/install/files.png)

Only the first row is highlighted in the screenshot. **Select both rows.** If Windows hides file extensions, the names may look identical. Look for the yellow folder icon and a separate Lua file.

## 2. Copy the folder and the file together

1. In the extracted `scripts` folder, select both entries and press **Ctrl+C**. If the folder contains exactly two entries, **Ctrl+A** selects both. Leave `dark_carnival` closed.
2. Open a second File Explorer window. Open the `scripts` folder in the copy of **Umbrella** you use. For example, if you installed Umbrella in `D:\Umbrella`, open `D:\Umbrella\scripts`. Your drive and folder name may differ.
3. Press **Ctrl+V**. If you’re updating, allow Windows to merge the folders and replace the existing Curtain Call files. Keep your other scripts.

If the extracted folder contains **only `scripts`**, you can copy that whole folder directly into **Umbrella** and allow Windows to merge the folders. Either method works. You only need to do this once.

## 3. Check the result

`dark_carnival.lua` sits **next to** the `dark_carnival` folder. Inside that folder, you should still see `main.lua` and the subfolders.

```text
Umbrella
└── scripts
    ├── dark_carnival.lua
    └── dark_carnival
        ├── main.lua
        ├── core
        ├── heroes
        └── …
```

## First run

1. At the **Dota 2 main menu**, open **Umbrella** and click **Reload ScriptSystem**.
2. Go to **Miscellaneous → Other → Dark Carnival**. Select the **Dark Carnival** tab and find **Quick start**.
3. Click **Automatic run**. Look for **Bot on · Manual pick**. You pick the hero and the bot plays the run.
4. Start matchmaking for the event, pick your hero and click **Ready**. All presets are built in.

<img src="assets/install/quick-en.png" width="622" alt="Quick start menu guide showing Automatic run and the Bot on · Manual pick status">

*Menu diagram using the script’s own labels. The highlighted button starts a standard run.*

> [!TIP]
> **Set up compatibility** enables dodging and adjusts Umbrella settings. To enable autoplay, click **Automatic run** or **Farm achievements**. Start matchmaking separately.

### Other modes and key bindings

- To collect rewards, pick **Souvenirs**, **Relics**, **Souvenirs + relics** or **Heroes 5+** under **Achievement goal**, then click **Farm achievements**. The bot picks a hero and readies up for you. For Heroes 5+, set the difficulty in the game.
- Select **Manual play** to control the hero with dodging enabled. Aim at an enemy and hold your combo key to use the combo.
- Use the key shown in **Quick start** to **pause or resume**. In the **Autoplay** tab, find **Pause Key** in the **Autoplay** section. For the combo, go to **Combat → Manual combo → Combo Key**.

> [!IMPORTANT]
> Curtain Call’s dodger temporarily disables both Umbrella dodgers, even when automatic setup is off. To restore them while keeping other features active, use **Autoplay → Controls and dodging → Restore Umbrella**. To stop all modes, click **Stop and restore Umbrella** in **Quick start**.

### If the menu is missing

After **Reload ScriptSystem**, look for a line like `[DarkCarnival] 4.2.6 loaded` in the Lua log. Your version number may differ. If the line is missing, compare the `scripts` path in the log with the folder you used. If you see a `dark_carnival.main` error, check that `scripts\dark_carnival\main.lua` exists and reload the scripts again.

| If you see this | How to fix it |
| --- | --- |
| `scripts\scripts\dark_carnival.lua` | Open the inner `scripts` and move both entries up one level. |
| `scripts\Dark-Carnival\scripts\…` | Open the innermost `scripts` and copy both entries to `Umbrella\scripts`. |
| `scripts\dark_carnival\dark_carnival.lua` | Move just the `dark_carnival.lua` loader up one level so it sits beside the folder. |
| Only `dark_carnival.lua` or lots of loose modules in `scripts` | Copy both entries from the extracted ZIP again, keeping the folder intact. |

[Latest release](https://github.com/int3re/dark-carnival-update/releases/latest) · [Project home](../README.md)
