# Screen Recorder Plugin

Hardware-accelerated screen recording for Noctalia using [gpu-screen-recorder](https://git.dec05eba.com/gpu-screen-recorder/about/).

## Features

- Hardware-accelerated screen recording
- Native and Flatpak backend detection with codec-aware automatic selection
- Runtime codec discovery from `gpu-screen-recorder --info`
- Share-compatible, crash-safe/shareable, and efficient-archive presets
- **Replay buffer** — continuously capture and save the last N seconds on demand
- Customizable video codecs (H264, HEVC, AV1, VP8, VP9, HDR variants)
- Audio recording with multiple sources (system output, microphone, both, or none)
- Adjustable frame rates (30-240 FPS)
- Configurable output resolution (Full HD, WUXGA, 4K, QHD, HD, or original)
- Configurable output directory
- Optional clipboard copy after recording
- Optional cursor recording
- Constant, variable, and content-matched frame-rate modes
- Validated, lossless MKV-to-MP4 remuxing for crash-safe recordings

## Requirements

- **gpu-screen-recorder** - The screen recording backend, installed natively or as Flatpak
  - Native executable: install `gpu-screen-recorder` with your package manager
  - Flatpak: `flatpak install flathub com.dec05eba.gpu_screen_recorder`
- **ffmpeg** and **ffprobe** - Required only for automatic MKV-to-MP4 remuxing
- **xdg-desktop-portal** and a compositor portal backend (wlr/hyprland/gnome etc)

## Installation

1. Copy this plugin to your Noctalia plugins directory:
   ```bash
   cp -r screen-recorder ~/.config/noctalia/plugins/
   ```

2. Add the widget to your bar through Noctalia settings

## Usage

### Bar Widget

- **Left Click**: Start/stop recording
- **Right Click**: Open plugin settings

### Settings

Configure the plugin through the settings panel:

- **Recording Preset**:
  - **Share-compatible** records H.264/AAC with limited color range and constant frame rate directly to MP4.
  - **Crash-safe/shareable** records H.264/AAC to MKV, then losslessly remuxes to MP4 with fast-start metadata. The MKV is removed only after `ffprobe` validates the MP4; it is preserved if any post-processing step fails.
  - **Efficient archive** records AV1/Opus to MKV.
  - **Custom** retains manual codec, container, frame-rate-mode, and post-processing choices.
  - If a named preset requests an unavailable video codec, the plugin warns and uses a codec reported by the selected backend so recording can still start.
- **Recorder Backend**: Automatic (prefers the installed backend supporting the selected codec), native executable, or Flatpak
- **Output Folder**: Where recordings will be saved (defaults to `~/Videos`)
- **Filename Pattern**: Pattern for generated filenames. Supports standard Qt date format tokens (e.g., `yyyy`, `MM`, `dd` etc.) and `unix` for Unix timestamp.
- **Video Source**: Choose between Portal (recommended) or Screen
- **Frame Rate**: Target FPS (30, 60, 120, or a custom value)
- **Frame-rate Mode**: Constant (CFR), variable (VFR), or content-matched
- **Video Quality**: Medium, High, Very High, or Ultra
- **Video Codec**: H264, HEVC, AV1, VP8, VP9 (+ HDR variants for screen source)
- **Color Range**: Limited (recommended) or Full
- **Resolution**: Output resolution limit (1920x1080, 1920x1200, 2560x1440, 3840x2160, 1280x720, or Original)
- **Audio Source**: None, System Output, Microphone, or Both
- **Audio Codec**: Opus (recommended) or AAC
- **After Recording**: Optionally remux an MKV recording to MP4 without re-encoding
- **Show Cursor**: Include mouse cursor in recording
- **Copy to Clipboard**: Automatically copy file after recording

#### Replay

- **Enable Replay Buffer**: Toggle the replay buffer feature on/off
- **Replay Duration**: Buffer length (15s, 30s, 60s, 2 min, 5 min, or custom)
- **Replay Storage**: Store buffer in RAM (faster, recommended) or Disk

### IPC Commands

Control the screen recorder via IPC for keybindings or scripts:

```bash
# Toggle recording on/off
qs -c noctalia-shell ipc call plugin:screen-recorder toggle

# Explicitly start recording
qs -c noctalia-shell ipc call plugin:screen-recorder start

# Explicitly stop recording
qs -c noctalia-shell ipc call plugin:screen-recorder stop

# Start the replay buffer
qs -c noctalia-shell ipc call plugin:screen-recorder startReplay

# Save the replay buffer (last N seconds)
qs -c noctalia-shell ipc call plugin:screen-recorder saveReplay

# Stop the replay buffer
qs -c noctalia-shell ipc call plugin:screen-recorder stopReplay

# Toggle replay buffer on/off
qs -c noctalia-shell ipc call plugin:screen-recorder toggleReplay
```

## Codec Detection

The plugin queries each installed backend with `gpu-screen-recorder --info` and lists the codecs reported by successful probes. Automatic mode prefers the native executable when it supports the selected codec, then tries the Flatpak backend. Opening the settings page while capture is idle retries detection. If a probe fails, the codec selector offers all known codecs and the installed backend is still allowed to try them so its normal error output can report any genuine codec failure. A successfully probed backend still rejects unsupported custom codec selections before launch; named presets instead fall back to a reported codec and warn once for that degradation per shell session.

## Video Codecs

- **H264**: Most compatible, good quality, works everywhere
- **HEVC (H.265)**: Better compression than H264, smaller files
- **AV1**: Best compression, smallest files, newer codec
- **VP8/VP9**: Open-source alternatives
- **HDR variants**: Available when using "Screen" source for high dynamic range content

## Audio Sources

- **None**: No audio recording
- **System Output**: Capture system sounds (what you hear)
- **Microphone Input**: Capture from microphone
- **Both**: Record both system and microphone audio

## Troubleshooting

### "Screen recorder not installed" error
Install gpu-screen-recorder:
```bash
# Arch Linux
sudo pacman -S gpu-screen-recorder

# Or via Flatpak
flatpak install com.dec05eba.gpu_screen_recorder
```

### "Desktop portals not running" error
Ensure xdg-desktop-portal and a compositor portal are running:
```bash
# Check if portals are running
pidof xdg-desktop-portal
pidof xdg-desktop-portal-wlr  # or -hyprland, -gnome, -kde

# Install if needed (example for Arch)
sudo pacman -S xdg-desktop-portal xdg-desktop-portal-wlr
```

### Recording fails with artifacts
Try changing the video source from "Portal" to "Screen" in settings.

### Recording stops immediately
- Check if the output directory exists and is writable
- Ensure gpu-screen-recorder has necessary permissions
- Check Noctalia logs for detailed error messages

### H.264 is unavailable on Fedora with Intel graphics

Fedora's codec-limited `libva-intel-media-driver` may omit hardware H.264 encoding. Replace it with RPM Fusion's `intel-media-driver`, or install the Flatpak GPU Screen Recorder backend and select **Automatic** or **Flatpak**. Confirm the result by checking the `section=video_codecs` output from the applicable backend:

```bash
gpu-screen-recorder --info
flatpak run --command=gpu-screen-recorder com.dec05eba.gpu_screen_recorder --info
```

Upgrading Noctalia alone does not add codecs; codec availability comes from GPU Screen Recorder and the host/Flatpak graphics driver stack.

### Automatic remux fails

Install both `ffmpeg` and `ffprobe`. The original MKV is retained on every remux or validation failure, and an existing MP4 is never overwritten.

## License

MIT License

## Credits

- Uses [gpu-screen-recorder](https://git.dec05eba.com/gpu-screen-recorder/about/) by dec05eba
- Part of the [Noctalia](https://github.com/noctalia-dev/noctalia-shell) plugin ecosystem
