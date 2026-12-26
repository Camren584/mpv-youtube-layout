# mpv YouTube Layout

A YouTube-style desktop player built as a single mpv Lua script. Move the pointer to reveal the controls. Hover a button for its name and shortcut. Press **?** for keyboard shortcuts or **Shift+I** for live playback statistics.

**[Download mpv-youtube-layout.lua](https://raw.githubusercontent.com/Camren584/mpv-youtube-layout/master/mpv-youtube-layout.lua)** · [Installation guide](#install) · [Example mpv.conf](mpv.conf.example) · [Shortcuts](#playback) · [Configuration](#options)

![Fullscreen player with the expanded volume slider and M shortcut](docs/player.jpg)

[Seek preview](docs/seeking.jpg) · [Skip indicator](docs/skip.jpg) · [Settings](docs/settings.jpg) · [Speed slider](docs/speed.jpg) · [Playlist](docs/playlist.jpg) · [Chapters](docs/chapters.jpg) · [Stats](docs/stats.jpg) · [Keyboard shortcuts](docs/shortcuts.jpg)

## Install

You need a recent [mpv](https://mpv.io/installation/) build with Lua and ASS overlays. For thumbnail previews, use a build with encoding support. This version was tested on Windows with mpv 0.42.0-303-gaf4a2cd74.

### 1. Find the configuration folder

Close mpv. Use the folder for your installation below. Create the folder and its `scripts` subfolder if necessary. On Windows, paste the path into the File Explorer address bar.

| Installation | Configuration folder | Controller location |
| --- | --- | --- |
| Windows | `%APPDATA%\mpv\` | `%APPDATA%\mpv\scripts\mpv-youtube-layout.lua` |
| Portable Windows | `portable_config\` beside `mpv.exe` | `portable_config\scripts\mpv-youtube-layout.lua` |
| Linux | `~/.config/mpv/` | `~/.config/mpv/scripts/mpv-youtube-layout.lua` |

If you start mpv with a custom configuration directory, use that directory instead. Some Windows builds also load an existing `mpv\mpv.conf` beside `mpv.exe`. Run `mpv -v` with a video and look for `Reading config file` to check which files are active. Back up your current `mpv.conf` and controller outside the scripts folder.

### 2. Install the script

1. Open [mpv-youtube-layout.lua](mpv-youtube-layout.lua) and click **Download raw file**, or [save the raw Lua file](https://raw.githubusercontent.com/Camren584/mpv-youtube-layout/master/mpv-youtube-layout.lua) with **Ctrl+S**.
2. Save it as `mpv-youtube-layout.lua` in the `scripts` folder from step 1. Check that the filename ends in `.lua`. Windows can append `.txt` if the save dialog is set to text files.
3. Move other on-screen controllers and the legacy `mpv_thumbnail_script_server.lua` out of `scripts`. Only the new Lua file is needed. Existing playlist helpers such as `autoload.lua` can stay.

### 3. Disable mpv's built-in controls

If you already have an active `mpv.conf`, merge the settings below and keep your personal preferences. For a fresh install, save [mpv.conf.example](https://raw.githubusercontent.com/Camren584/mpv-youtube-layout/master/mpv.conf.example) as `mpv.conf` in the configuration folder.

```ini
osc=no
osd-bar=no
border=no
keep-open=yes
keepaspect-window=no
volume-max=100
```

Only `osc=no` is required. The other settings hide mpv's built-in adjustment bar and window border, keep the last frame visible, allow free resizing and set the normal volume ceiling to 100%. **Volume boost** can raise it to 200%.

**Upgrading from an earlier version?** Move the previous controller outside `scripts` before installing `mpv-youtube-layout.lua` so only one controller loads. If you customized the controller options, rename its file in `script-opts` to `mpv-youtube-layout.conf`. Keep your settings inside the file.

### 4. Check the installation

Open a local video in a new mpv process. Move the mouse to reveal the red timeline, hover the speaker to expand the volume slider and press **?** to open the keyboard shortcuts panel. Press **Esc** to close it.

### Troubleshooting and removal

- **Two control bars** — Check that the active `mpv.conf` contains `osc=no` and only one controller is installed.
- **No controls** — Check the folder and file extension. If you use `portable_config`, put both the script and configuration there as shown above.
- **Shortcut conflicts** — The controller supplies the bindings below. Set `shortcuts=no` in [the options file](#options) to use your keyboard mappings. Custom bindings go in `input.conf`. Lines such as `RIGHT seek 5 exact` cause errors in `mpv.conf`.
- **No preview image** — Try a seekable local video first. See [media support](#media-and-platform-support) for decoder requirements and network behavior.
- **Update or uninstall** — Close mpv. To update, replace just `mpv-youtube-layout.lua`. To uninstall, move it outside `scripts` and restore your backed-up configuration and controller. To return to mpv's own controls, set `osc=yes` and restore `border=yes` if desired.

## Playback

| Action | Control |
| --- | --- |
| Play or pause | Click the video, K or Space |
| Temporary 2× speed | Hold Space or hold the left mouse button during playback |
| Fullscreen | Double-click the video or press F |
| Floating miniplayer | I toggles the always-on-top window |
| Maximize or restore | T |
| Seek 5 seconds | Left or Right arrow, or scroll on the timeline |
| Seek 10 seconds | J or L |
| Seek by percentage | 0 through 9 for 0% through 90% |
| Jump to start or end | Home or End |
| Previous or next chapter | Ctrl+Left or Ctrl+Right |
| Previous or next video | The paired playlist buttons, Shift+P or Shift+N |
| Previous or next frame | Comma or period |
| Adjust playback speed | < or > for 0.25× steps, or Settings → Playback speed |
| Mute or unmute | M or click the speaker |
| Change volume | Up or Down, scroll on the speaker, or drag its expanded slider |
| Toggle captions | C |
| Toggle file loop or playlist autoplay | R or A |
| Open settings | G or the gear |
| Browse chapters, transcript or playlist | H, V or P |
| Copy path or URL | Ctrl+C, or Ctrl+Shift+C to include the time |
| Screenshot | S |
| Stats for nerds or keyboard shortcuts | Shift+I or ? |
| Close an overlay or leave fullscreen | Esc |

Drag the red timeline handle to preview a position and release to seek. Pull upward during the drag for ten times finer horizontal control. Repeated skips in the same direction accumulate in a red badge. Click the time display to toggle remaining time. Drag on empty video to move a window.

When paused, the controls fade after three seconds of inactivity, even if the pointer rests on a button. Move the mouse to bring them back. Open menus, panels and active drags stay visible.

In a playlist, hover **Previous** or **Next** to [preview the adjacent video](docs/next.jpg). Previous restarts the first item when there is no earlier video. Press **P** to see the playlist with thumbnails for local videos. Very narrow windows omit the paired buttons.

### Settings and captions

Right-click for loop, copy, screenshot and diagnostics actions. Press **G** to open Settings. Use the wheel, arrows and Enter to navigate.

- **Playback speed** — Drag from 0.25× to 3×. The minus and plus buttons, wheel and Up/Down keys adjust by 0.05×. Presets apply immediately. Choose **1.0** to reset, then use the back arrow or Enter to return to Settings.
- **Volume boost** — Replaces Voice boost. Enabling it unlocks up to 200% without increasing the current level. The mark halfway along the expanded slider is 100%. The red part indicates amplification above 100%, which can cause distortion. Drag, scroll or use Up/Down outside the menu. Turning boost off brings levels above 100% back down and restores mpv’s previous volume limit.
- **Stable volume** — Smooths changes in loudness with FFmpeg’s `dynaudnorm` audio filter. Select an audio track first. The filter must be available in your mpv build.
- **Transcript** — Press **V** to browse timed text from the selected subtitle track. Click a line to seek to it. If the list is empty, pick a text track in **Subtitles/CC** or drop an SRT file onto the video. Only cues loaded by mpv appear, so the list can grow during playback. Image subtitles and spoken audio alone cannot supply the text.
- **Sleep timer** — Pauses playback after the chosen interval.

## Media and platform support

- For local seek previews, the controller starts a silent mpv decoder as the pointer approaches the timeline, reuses it while scrubbing and closes it after ten idle seconds. Playlist thumbnails, direct network previews and the fallback decoder use single-frame encoding. Only visible playlist entries and hovered neighbors are requested. Up to 32 temporary frames are cached per video.
- The script uses the adjacent mpv executable on Windows and `mpv` on PATH elsewhere. It reserves bitmap overlay IDs 40–59. Set `thumbnails=no` to keep the timeline timestamps and disable preview processes.
- Chapters use the file's chapter list. Quality selects among video tracks actually exposed by the file or stream.
- The floating action row provides loop, screenshot, transcript, copy, chapters, miniplayer and more options. There is no account integration, voting, comments, shopping or cloud transcription. Clipboard, dragging and window placement depend on platform support.
- Stats display mpv's own frame, codec, cache and audio information. Shortcuts are read from active input bindings. See the [mpv manual](https://mpv.io/manual/master/) for property and command details.

## Options

Place overrides in `script-opts/mpv-youtube-layout.conf` under the mpv configuration directory. The defaults are shown below. Set `shortcuts=no` to keep the player's existing keyboard bindings. The mouse controls remain active. Legacy layout and thumbnail-worker options do not apply.

For command-line overrides, use the hyphenated prefix, as in `--script-opts=mpv-youtube-layout-volumeStep=7`. For custom `script-binding` or `script-message-to` commands in `input.conf`, mpv uses the client name `mpv_youtube_layout` with underscores.

```ini
scale=1
hideDelay=2.6
pauseHideDelay=3
skipBy=5
skipByMore=10
volumeStep=5
shortcuts=yes
showShortcutTooltip=yes
showChapterTooltip=yes
showPictureInPictureButton=yes
pipGeometry=30%+-18+-18
pipAllWorkspaces=yes
thumbnails=yes
thumbnailSize=360
networkPreviews=no
font=Arial
# ASS colors use BBGGRR order
seekbarFgColor=3300FF
```

Network previews are opt-in. They open the direct HTTP(S) media URL again, without browser cookies or a site extractor. Watch pages, authenticated streams and live media may only show timestamps.

## Test the controller

From the repository root, run the following commands with mpv on PATH. Use a fresh location for the generated sample. The test needs a desktop that can fit a 1280 × 720 client window. Leave the pointer still while it runs. The script sends real mpv input commands and exits with the number of failed checks.

```sh
mpv --no-config --no-audio --ovc=libx264 --ovcopts=preset=ultrafast --o=sample.mp4 "av://lavfi:testsrc2=size=960x540:duration=45:rate=10"
mpv --no-config --osc=no --no-border --geometry=1280x720+0+0 --input-cursor-passthrough=yes --no-audio --pause --volume=60 --script=mpv-youtube-layout.lua --script=tests/controls.lua sample.mp4
```

This project is a fork of [Zren/mpv-osc-tethys](https://github.com/Zren/mpv-osc-tethys). The legacy thumbnail worker retains its original licensing and credits.
