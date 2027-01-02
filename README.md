# mpv YouTube Layout

A YouTube-style controller for mpv with a slide-up playlist, seek previews, a speed slider and a floating miniplayer. The icons, preview decoder and caption fixes are built into one Lua script.

**[Download the install ZIP](https://github.com/Camren584/mpv-youtube-layout/releases/latest/download/mpv-youtube-layout.zip)** · [Lua only](https://github.com/Camren584/mpv-youtube-layout/releases/latest/download/mpv-youtube-layout.lua) · [Release notes](https://github.com/Camren584/mpv-youtube-layout/releases/latest) · [Install](#install) · [Screenshots](#screenshots) · [Shortcuts](#playback) · [Options](#options)

## Demo

Watch the 45-second v1.4.0 walkthrough. It shows how to preview a scene, browse the playlist, follow timed lyrics and adjust audio and subtitle timing.

https://github.com/user-attachments/assets/14239dc2-2928-453a-a54e-55dec328f92b

**AI disclosure** — I used OpenAI Codex to help write, debug and test code for this fork, draft the documentation and produce the demo. The video and screenshots show the controller running in mpv over landscapes generated with code. The demo adds a pointer, shortcut labels and close-ups.

## Screenshots

![The player with the volume slider open, an M shortcut hint and chapter markers](docs/player.jpg)

| Hover the timeline to preview a frame | Scroll down or press V to open the playlist |
| --- | --- |
| ![Preview showing the time and chapter at the pointer](docs/seeking.jpg) | ![More videos with local thumbnails, durations and the current video marked](docs/playlist.jpg) |
| **Press H to jump to a chapter** | **Press Shift+V to find a subtitle line** |
| ![Chapter previews with timestamps, copy and loop controls](docs/chapters.jpg) | ![Transcript with the current line from a timed LRC file highlighted](docs/transcript.jpg) |

<details>
<summary>Audio and subtitle timing</summary>

| Audio tracks and delay | Subtitle tracks and delay |
| --- | --- |
| ![Audio delay set to 300 ms earlier](docs/audio-delay.jpg) | ![Subtitle delay set to 400 ms later with the Ctrl+9 reset shortcut visible](docs/subtitle-delay.jpg) |
| **Click the value to type milliseconds** | **Press Z or X to adjust subtitle timing** |
| ![Entering an audio offset of minus 375 milliseconds](docs/exact.jpg) | ![Centered subtitle delay notification below the video title](docs/notification.jpg) |

</details>

<details>
<summary>Seeking, skipping and the next video</summary>

| Pull up for precise seeking | Browse the timeline in steps |
| --- | --- |
| ![Dragging upward makes horizontal seeking ten times finer](docs/precise.jpg) | ![Timeline entries with timestamps and chapter names](docs/timeline.jpg) |
| **Skip forward twice** | **Hover Next** |
| ![A red plus ten badge after two five-second skips](docs/skip.jpg) | ![Next video preview with its keyboard shortcut](docs/next.jpg) |

</details>

<details>
<summary>Settings, playback speed, quality, subtitles, volume boost and sleep timer</summary>

| Settings | Playback speed |
| --- | --- |
| ![Settings with audio, subtitle and video choices](docs/settings.jpg) | ![Speed slider with buttons and presets](docs/speed.jpg) |
| **Video quality** | **Subtitles/CC** |
| ![Quality choices from a file with three video tracks](docs/quality.jpg) | ![English Subtitles selected over Signs/Songs](docs/subtitles.jpg) |
| **Volume boost** | **Sleep timer** |
| ![Volume slider above the 100 percent mark](docs/boost.jpg) | ![Sleep timer choices from ten minutes to one hour](docs/sleep.jpg) |

</details>

<details>
<summary>Stats for nerds and keyboard shortcuts</summary>

| Shift+I | ? |
| --- | --- |
| ![Stats showing the viewport, resolution, codecs and buffer health](docs/stats.jpg) | ![Keyboard shortcuts read from mpv's active bindings](docs/shortcuts.jpg) |

</details>

For larger text, see the [font size comparison](#text-size).

## Install

Install [mpv](https://mpv.io/installation/) first. Use a recent build with Lua and ASS overlays. Encoding support is needed for playlist thumbnails and fallback previews. This controller was tested on Windows with mpv 0.42.0-303-gaf4a2cd74.

### 1. Download and extract

Close mpv. Download [mpv-youtube-layout.zip](https://github.com/Camren584/mpv-youtube-layout/releases/latest/download/mpv-youtube-layout.zip) from the release assets and extract it to a temporary folder. The ZIP includes `INSTALL.txt`, a starter `mpv.conf`, the controller in `scripts` and optional settings in `script-opts`.

### 2. Find your mpv configuration folder

Create the folder if it does not exist. On Windows, paste the path into the File Explorer address bar.

| Installation | Configuration folder | Controller location |
| --- | --- | --- |
| Windows | `%APPDATA%\mpv\` | `%APPDATA%\mpv\scripts\mpv-youtube-layout.lua` |
| Portable Windows | `portable_config\` beside `mpv.exe` | `portable_config\scripts\mpv-youtube-layout.lua` |
| Linux | `~/.config/mpv/` | `~/.config/mpv/scripts/mpv-youtube-layout.lua` |

If you start mpv with a custom configuration directory, use that directory instead. Some Windows builds also load an existing `mpv\mpv.conf` beside `mpv.exe`. Run `mpv -v` with a video and look for `Reading config file` to check which files are active. Back up your current `mpv.conf` and controller outside the scripts folder.

### 3. Install or update

- **Fresh install** — Copy `mpv.conf`, `scripts` and `script-opts` from the extracted ZIP directly into the empty configuration folder.
- **Existing mpv setup** — Copy only [mpv-youtube-layout.lua](https://github.com/Camren584/mpv-youtube-layout/releases/latest/download/mpv-youtube-layout.lua) into `scripts`. Create that subfolder if needed. Set `osc=no` in your active `mpv.conf`. Keep the rest of your configuration.
- **Upgrading** — Replace only `scripts/mpv-youtube-layout.lua` and restart mpv. **Keep your existing `script-opts/mpv-youtube-layout.conf`.** The Lua script supplies defaults for any settings missing from your file.

In your existing file, add `fontScale=1.35` for larger text or `useSystemScroll=no` for three lines per wheel notch. If you previously set a positive `playlistScrollStep`, change it to `0` for `useSystemScroll` to take effect.

The [updated settings template](script-opts/mpv-youtube-layout.conf) is optional. Its lines starting with `#` are comments. If you prefer the new template, back up your current file and copy your customized settings into the new one.

If you’re upgrading from an older layout, move any previous controller, legacy thumbnail server and standalone `prefer-english-dialogue.lua` outside `scripts` to avoid duplicates. If your options file has an older name, rename it to `script-opts/mpv-youtube-layout.conf`. Playlist helpers such as `autoload.lua` can stay.

The [starter configuration](mpv.conf.example) uses these settings.

```ini
osc=no
osd-bar=no
border=no
keep-open=yes
keepaspect-window=no
volume-max=100
```

Only `osc=no` is required. The other settings hide mpv's built-in adjustment bar and window border, keep the last frame visible, allow free resizing and set the normal volume ceiling to 100%. **Volume boost** can raise it to 200%.

### 4. Check the installation

Open a local video in a new mpv process. Move the mouse to reveal the red timeline, hover the speaker to expand the volume slider and press **?** to open the keyboard shortcuts panel. Press **Esc** to close it.

### Troubleshooting and removal

- **Two control bars** — Check that the active `mpv.conf` contains `osc=no` and only one controller is installed.
- **No controls** — Check the folder and file extension. If you use `portable_config`, put both the script and configuration there as shown above.
- **Shortcut conflicts** — The controller supplies the bindings below. Set `shortcuts=no` in [the options file](#options) to use your keyboard mappings. Custom bindings go in `input.conf`. Lines such as `RIGHT seek 5 exact` cause errors in `mpv.conf`.
- **No preview image** — Try a seekable local video first. See [media support](#media-and-platform-support) for decoder requirements and network behavior.
- **Uninstall** — Close mpv. Move `mpv-youtube-layout.lua` outside `scripts` and restore your backed-up configuration and controller. To return to mpv's own controls, set `osc=yes` and restore `border=yes` if desired.

## Playback

| Action | Control |
| --- | --- |
| Play or pause | Click the video, K or Space |
| Temporary 2× speed | Hold Space or hold the left mouse button during playback |
| Fullscreen | Double-click the video or press F |
| Floating miniplayer | I toggles the always-on-top window |
| Theater mode (maximize or restore the window) | T or the screen with two chevrons |
| Seek 5 seconds | Left or Right arrow, or scroll on the timeline |
| Seek 10 seconds | J or L |
| Seek by percentage | 0 through 9 for 0% through 90% |
| Jump to start or end | Home or End |
| Previous or next chapter | `[` or `]` (also Ctrl+Left or Ctrl+Right) |
| Previous or next video | The paired playlist buttons, Shift+P or Shift+N |
| Previous or next frame | Comma or period |
| Adjust playback speed | < or > for 0.25× steps, or Settings → Playback speed |
| Mute or unmute | M or click the speaker |
| Change volume | Up or Down, scroll on the speaker, or drag its expanded slider |
| Move audio earlier or later by 100 ms | Ctrl+− or Ctrl++ |
| Move subtitles earlier or later by 100 ms | Z or X |
| Adjust audio or subtitle timing | In Settings, select Audio tracks or Subtitles/CC and expand the delay heading below the tracks |
| Enter an exact delay | Click the value, type signed milliseconds, then press Enter to apply or Esc to cancel |
| Reset audio delay to zero | Ctrl+0 |
| Reset subtitle delay to zero | Ctrl+9 |
| Toggle captions | C |
| Toggle file loop or playlist autoplay | R or A |
| Open settings | G or the gear |
| More videos (playlist) | Scroll down over the video, V or P |
| Browse chapters or transcript | H or Shift+V |
| Copy path or URL | Ctrl+C, or Ctrl+Shift+C to include the time |
| Screenshot | S |
| Stats for nerds or keyboard shortcuts | Shift+I or ? |
| Close an overlay or leave fullscreen | Esc |

Drag the red timeline handle to preview a position and release to seek. Pull upward during the drag for ten times finer horizontal control. Repeated skips in the same direction accumulate in a red badge. Click the time display to toggle remaining time. Drag on empty video to move a window.

Press the square bracket keys beside P without Shift to move between chapters. Each press steps one chapter, even when paused. You can also hold Ctrl and tap the left or right arrow. Use `<` and `>` or the speed slider for playback speed.

**A/V delay** is the manual audio offset. A positive value plays the sound later. For example, 1800 ms means the sound is delayed by 1.8 seconds. Press Ctrl+0 to clear it, or hold Ctrl and tap minus to reduce it in 100 ms steps. On a US keyboard, Ctrl+Shift+= increases it. These adjustments leave caption timing alone.

When paused, the controls fade after three seconds of inactivity, even if the pointer rests on a button. Move the mouse to bring them back. Open menus, panels and active drags stay visible.

### More videos

Scroll down over the video to reveal the playlist. A gentle scroll opens it slowly and a quick flick opens it faster. Lift your fingers and swipe again to browse without moving the pointer. If the second swipe starts during the opening animation, the cards move once the panel settles.

On supported Windows touchpads, 64-bit mpv with LuaJIT checks two-finger contact while mpv has focus. This separates a new swipe from the first swipe’s momentum. The script does not track finger positions or save touchpad reports. When contact data is unavailable, a 160 ms pause between wheel events separates gestures.

You can also click the bottom center arrow or press **V** or **P**. When you open it this way, the first scroll browses the list. Click a thumbnail or use the arrow keys and **Enter** to choose a video. To close the playlist, scroll up once more at the top, click the down arrow or press **Esc**.

Lists ease into place with a slight bounce. Dragging a scrollbar gives you direct control. The wheel still seeks over the timeline and changes volume over the speaker or its slider.

More videos, Timeline, Chapters and Transcript follow your Windows mouse wheel setting by default. Each line moves all four lists by the height of one transcript row. At three lines per notch, that’s two chapter rows or part of a playlist card. **One screen at a time** moves one visible page of the open list. A setting of zero disables wheel scrolling in these lists.

Windows builds with LuaJIT read the setting on each scroll. Other Windows builds check at startup and when mpv regains focus. Other platforms and unavailable settings default to three lines per notch.

In `script-opts/mpv-youtube-layout.conf`, leave `useSystemScroll=yes` and `playlistScrollStep=0` for automatic scrolling. Set `useSystemScroll=no` to fix the distance at three lines. A `playlistScrollStep` from `0.01` to `1` takes priority over both settings and moves a fraction of each list’s row height. Use `0.21` to restore the slower scrolling.

The grid adapts from three columns to one as the window narrows. It uses your mpv playlist, including files added by playlist helpers. Hover **Previous** or **Next** to [preview the adjacent video](docs/next.jpg). Previous restarts the first item when there is no earlier video. Very narrow windows omit the paired buttons.

Once playback starts, mpv prepares thumbnails for up to 24 nearby local entries in the background, starting with the current row. As you scroll, the player moves the visible thumbnails together and prepares the next rows. Switching videos reuses cached images. If you open the playlist immediately or jump a long way, a few images may still be loading. Set `preloadThumbnails=no` to load covers on demand.

### Settings and captions

Right-click for the [context menu](docs/context.jpg) with loop, copy, screenshot and diagnostics actions. Press **G** to open Settings. Use the wheel, arrows and Enter to navigate.

- **Playback speed** — Drag from 0.25× to 3×. The minus and plus buttons, wheel and Up/Down keys adjust by 0.05×. Presets apply immediately. Choose **1.0** to reset, then use the back arrow or Enter to return to Settings.
- **Audio tracks and Subtitles/CC** — Click a track or use Up/Down and Enter to select it. In long lists, scroll over the tracks or drag the scrollbar. The heading and delay controls stay in place. The back arrow returns to Settings.
- **Collapsible sections** — Click a heading or its chevron to show or hide that section. Track lists open expanded. Both delays start collapsed and show the current offset. The controller remembers each delay section independently in `mpv-youtube-layout.state` in your mpv config folder. It saves only whether the sections are open. With `--no-config` or a read-only folder, the choices last for the current session.
- **Audio delay and Subtitle delay** — Drag left for earlier playback or right for later playback. The slider, −/+ buttons, wheel over the delay controls and Left/Right keys adjust timing in 100 ms steps. The slider starts at ±5 seconds and expands for larger offsets. Hover over **Reset** to see the shortcut. **Ctrl+0** clears audio delay and **Ctrl+9** clears subtitle delay. Each leaves the other offset untouched.
- **Exact timing** — Click the value beside the pencil and type a whole number of milliseconds, such as `-375` for 375 ms earlier. Press Enter or click the check mark to apply. Esc or × discards the edit.
- **Volume** — The speaker shows an outline with an × when muted or at zero, one wave up to 50% and two waves above 50%. Use Up/Down during playback, scroll over the speaker or drag its slider.
- **Volume boost** — Enabling it unlocks up to 200% without increasing the current level. The mark halfway along the expanded slider is 100%. The red part indicates amplification above 100%, which can cause distortion. Turning boost off brings levels above 100% back down and restores mpv’s previous volume limit.
- **Stable volume** — Smooths changes in loudness with FFmpeg’s `dynaudnorm` audio filter. Select an audio track first. The filter must be available in your mpv build.
- **English dialogue** — When mpv automatically picks an English or unlabelled partial track such as **Signs/Songs**, the controller looks for full English subtitles. It respects explicit track choices and disabled subtitles. Use **Settings → Subtitles/CC** to switch tracks, or set `preferEnglishDialogue=no` to keep mpv’s automatic choice.
- **Closed captions** — On resume, the controller checks a small sample of a local MP4 for embedded caption packets. When detected, mpv can prepare the EIA-608 track before decoding the video and use a five-second lead-in. If the track still needs to be discovered, the controller keeps the eight-second fallback on seekable local videos without a separate subtitle track. It restores normal seek settings if no EIA-608 track is active.
- **Seeking with captions** — Exact seeks keep five seconds of earlier video to rebuild the caption. Longer custom settings are preserved. The first skip takes effect immediately. Rapid repeats are grouped so the decoder can go directly to the new position. Selecting a previously inactive EIA-608 track with **C** or **Subtitles/CC** also rebuilds the current line locally. Set `repairClosedCaptions=no` to opt out. The repair cannot restore data missing from the source or change text burned into the picture.
- **Transcript** — Press **Shift+V** to browse timed text. Click a line to seek to it, including the current subtitle delay. Choose a text track in **Subtitles/CC** or drop an SRT or LRC file onto mpv. For most formats the list grows as mpv loads more cues. Image subtitles and spoken audio alone cannot supply the text.
- **Timed lyrics** — Transcript reads the full selected local UTF-8 `.lrc` file, even after a late start. It handles repeated timestamps, blank lines and inline word timing. With no track selected, it also looks for a matching file such as `song.lrc` beside `song.flac`. Standalone lyrics honor the LRC offset tag. For a selected track the timings follow mpv's text decoder. Use `--force-window=yes` if an audio file has no player window.
- **Sleep timer** — Pauses playback after the chosen interval.
- **[Quality](docs/quality.jpg)** — Switches among the video tracks mpv has loaded. A label such as **1080p60** means 1080 lines at about 60 frames per second. **Auto** returns to mpv’s default track selection for this file. It does not adapt the bitrate as network speed changes. With one video track, the menu shows **Only quality available**. The controller cannot add missing resolutions or fetch other versions of a stream.

### Notifications and Stats for nerds

Standard mpv adjustments such as subtitle delay, debanding, zoom and track changes use the same centered notification as volume. The controller leaves explicit input.conf bindings in control. Native messages that mpv handles directly, including custom `show-text` output, use a centered translucent box below the title. Scripts that draw their own overlays keep their own appearance.

Press **Shift+I** to open Stats for nerds. Click a tab or use the left and right arrows to change pages. Scroll with the wheel, the up and down arrows or the scrollbar. **?** opens the smoothly scrolling keyboard reference.

| Page | Readings |
| --- | --- |
| Overview | Viewport, frames, resolution, codecs, sync and live cache graphs |
| Media | File tags, chapters, display, video and audio formats, HDR, frame details and filters |
| Timings | GPU rendering passes and totals, with last, average and peak times in microseconds |
| Cache | Packet queue, read-ahead, memory, disk, seeks and buffered ranges |
| Tracks | Video, audio and subtitle tracks with their IDs, flags, languages and codec details |
| Sync | Display timing, dropped frames, speed corrections and rolling sync measurements |
| Perf | Internal performance counters reported by mpv |

Available readings depend on the file, playback state, output driver and mpv build. The keyboard reference and stats use the same wheel preferences as the playlist, with one system line per text row.

## Media and platform support

- For local seek previews, the controller starts a silent mpv decoder in the background and closes it after ten idle seconds. With `preloadThumbnails=no`, it waits until you approach the timeline. While you scrub, a cached image or nearby keyframe appears first. When you stop, mpv refines the preview at the selected half-second mark. Clicking or dragging still seeks to the time you chose.
- Playlist thumbnails, direct network previews and the fallback decoder use single-frame encoding. The playlist decodes one local cover at a time. It keeps up to 32 temporary covers separately from up to 32 seek frames. Closing mpv clears both caches.
- The script uses the adjacent mpv executable on Windows and `mpv` on PATH elsewhere. It reserves bitmap overlay IDs 40 and 41. Set `thumbnails=no` to keep the timeline timestamps and disable preview processes.
- Chapters use the file's chapter list.
- The floating action row provides loop, screenshot, transcript, copy, chapters, miniplayer and more options. There is no account integration, voting, comments, shopping or cloud transcription. Clipboard, dragging and window placement depend on platform support.
- Stats display mpv's own frame, codec, cache and audio information. Shortcuts are read from active input bindings. See the [mpv manual](https://mpv.io/manual/master/) for property and command details.

## Options

Place overrides in `script-opts/mpv-youtube-layout.conf` under the mpv configuration directory. The ZIP includes a [commented template](script-opts/mpv-youtube-layout.conf). Remove the leading `#` from a setting to override its default, then restart mpv. Set `shortcuts=no` to keep the player's existing keyboard bindings. The mouse controls remain active.

For command-line overrides, use the hyphenated prefix, as in `--script-opts=mpv-youtube-layout-volumeStep=7`. For custom `script-binding` or `script-message-to` commands in `input.conf`, mpv uses the client name `mpv_youtube_layout` with underscores.

```ini
scale=1
fontScale=1
hideDelay=2.6
pauseHideDelay=3
skipBy=5
skipByMore=10
volumeStep=5
useSystemScroll=yes
playlistScrollStep=0
shortcuts=yes
showShortcutTooltip=yes
showChapterTooltip=yes
showPictureInPictureButton=yes
pipGeometry=30%+-18+-18
pipAllWorkspaces=yes
thumbnails=yes
preloadThumbnails=yes
thumbnailSize=360
networkPreviews=no
preferEnglishDialogue=yes
repairClosedCaptions=yes
font=Arial
# ASS colors use BBGGRR order
seekbarFgColor=3300FF
```

Network previews are opt-in. They open the direct HTTP(S) media URL again, without browser cookies or a site extractor. Watch pages, authenticated streams and live media may only show timestamps.

### Text size

Keep `scale=1` and try `fontScale=1.35` for larger controller text with the same button and icon sizes. Menus and rows make room for the text. Video subtitles keep their own mpv styling. The default is `1`, with a supported range of `0.5` to `2`.

| `fontScale=1` | `fontScale=1.35` |
| --- | --- |
| ![Default title, time display and Copy link or path tooltip](docs/share.jpg) | ![Larger title, time display and tooltip with the same icons](docs/font-scale.jpg) |

## Test the controller

From the repository root, run the following commands with mpv on PATH. Use a fresh location for the generated sample. The test needs a desktop that can fit a 1280 × 720 client window. Leave the pointer still while it runs. The script sends real mpv input commands and exits with the number of failed checks.

```sh
mpv --no-config --no-audio --ovc=libx264 --ovcopts=preset=ultrafast --o=sample.mp4 "av://lavfi:testsrc2=size=960x540:duration=45:rate=10"
mpv --no-config --osc=no --no-border --geometry=1280x720+0+0 --input-cursor-passthrough=yes --no-audio --pause --volume=60 --script=mpv-youtube-layout.lua --script=tests/controls.lua sample.mp4
mpv --no-config --osc=no --no-border --geometry=1280x720+0+0 --input-cursor-passthrough=yes --no-audio --pause --script-opts=mpv-youtube-layout-useSystemScroll=no --script=mpv-youtube-layout.lua --script=tests/playlist.lua --external-file=sample.mp4 sample.mp4
mpv --no-config --no-audio --vo=null --pause --script=tests/fontscale.lua sample.mp4
mpv --no-config --no-audio --vo=null --pause --slang=eng --script=mpv-youtube-layout.lua --script=tests/captions.lua sample.mp4
```

The playlist and panel tests set a fixed three-line scroll distance so their click targets work with any Windows setting. The playlist test loads the sample twice to expose two video tracks. It checks background loading, thumbnail reuse, wheel distance, clicks on clipped rows, cover visibility during scrolling and the Quality menu. It needs an mpv build with encoding support. The font size test checks rendered labels, tooltip widths, container sizes and scrolling at larger text sizes. The last command checks subtitle selection with temporary in-memory tracks.

The panel test uses a longer sample so the Timeline tab has enough rows to scroll. It creates chapters just after frame boundaries and an in-memory transcript, then checks repeated paused chapter jumps, wheel movement, clicks and scrollbar dragging. It switches to `tests/timing.lrc` to check early and repeated cues after a late seek, then switches back to SRT.

```sh
mpv --no-config --no-audio --ovc=libx264 --ovcopts=preset=ultrafast --o=long.mp4 "av://lavfi:testsrc2=size=480x270:duration=900:rate=2"
mpv --no-config --osc=no --no-border --geometry=1280x720+0+0 --input-cursor-passthrough=yes --no-audio --pause --script-opts=mpv-youtube-layout-useSystemScroll=no --script=mpv-youtube-layout.lua --script=tests/panels.lua long.mp4
```

To test resume behavior, use a local video with embedded EIA-608 captions. Replace `video.mp4` and `120` with the file and a timestamp in seconds in the middle of a dialogue line. The test compares the caption on opening and after an exact seek with the line shown during uninterrupted playback. If the captions are the first subtitle track, it also checks enabling them with **C** while paused.

```sh
mpv --no-config --vo=null --no-audio --pause --start=120 --script=mpv-youtube-layout.lua --script=tests/resume.lua video.mp4
```

## Credits

This project is a fork of [Zren/mpv-osc-tethys](https://github.com/Zren/mpv-osc-tethys).

Thanks to [@tachycodia](https://github.com/tachycodia) for [independent text sizing, improved width estimates and tests](https://github.com/Camren584/mpv-youtube-layout/pull/2).
