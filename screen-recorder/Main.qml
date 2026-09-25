import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Services.UI
import qs.Services.System
import qs.Services.Compositor
import "ScreenRecorderUtils.js" as RecorderUtils

Item {
    id: root

    property var pluginApi: null

    property bool isRecording: false
    property bool isPending: false
    property bool hasActiveRecording: false
    property string outputPath: ""
    readonly property bool isAvailable: nativeInstalled || flatpakInstalled
    property string detectedMonitor: ""
    property bool usePrimeRun: false

    // Backend capability state
    property bool backendCheckFinished: false
    property bool nativeInstalled: false
    property bool nativeProbeFinished: false
    property bool nativeProbeSucceeded: false
    property var nativeCodecs: []
    property bool flatpakInstalled: false
    property bool flatpakProbeFinished: false
    property bool flatpakProbeSucceeded: false
    property var flatpakCodecs: []
    property bool ffmpegAvailable: false
    property bool ffprobeAvailable: false
    property string activeRecordingBackend: ""
    property string activeReplayBackend: ""
    property string activeRecordingCodec: ""
    property string activeReplayCodec: ""
    property bool activeRecordingNeedsRemux: false
    property bool activeReplayNeedsRemux: false
    property bool recordingStopRequested: false
    property var remuxQueue: []
    property var currentRemuxJob: null
    property int currentRemuxExitCode: -1
    property var warnedPresetDegradations: ({})

    // Replay state
    property bool isReplaying: false
    property bool isReplayPending: false

    // Discover installed backends and post-processing tools without interpolating settings.
    Process {
        id: backendChecker
        running: true
        command: ["sh", "-c", "command -v gpu-screen-recorder >/dev/null 2>&1 && echo native; command -v flatpak >/dev/null 2>&1 && flatpak info com.dec05eba.gpu_screen_recorder >/dev/null 2>&1 && echo flatpak; command -v ffmpeg >/dev/null 2>&1 && echo ffmpeg; command -v ffprobe >/dev/null 2>&1 && echo ffprobe; true"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}

        onExited: function (exitCode) {
            running = false;
            const tools = String(backendChecker.stdout.text || "").trim().split("\n");
            nativeInstalled = tools.indexOf("native") !== -1;
            flatpakInstalled = tools.indexOf("flatpak") !== -1;
            ffmpegAvailable = tools.indexOf("ffmpeg") !== -1;
            ffprobeAvailable = tools.indexOf("ffprobe") !== -1;
            backendCheckFinished = true;

            if (nativeInstalled) {
                nativeInfoProcess.running = true;
            } else {
                nativeProbeFinished = true;
            }
            if (flatpakInstalled) {
                flatpakInfoProcess.running = true;
            } else {
                flatpakProbeFinished = true;
            }
        }
    }

    Process {
        id: nativeInfoProcess
        command: ["gpu-screen-recorder", "--info"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (exitCode) {
            nativeCodecs = RecorderUtils.parseSupportedCodecs(
                String(nativeInfoProcess.stdout.text || "") + "\n" + String(nativeInfoProcess.stderr.text || "")
            );
            nativeProbeSucceeded = exitCode === 0;
            nativeProbeFinished = true;
            Logger.i("ScreenRecorder", "Native codecs: " + (nativeCodecs.join(", ") || "none"));
        }
    }

    Process {
        id: flatpakInfoProcess
        command: ["flatpak", "run", "--command=gpu-screen-recorder", RecorderUtils.flatpakAppId, "--info"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (exitCode) {
            flatpakCodecs = RecorderUtils.parseSupportedCodecs(
                String(flatpakInfoProcess.stdout.text || "") + "\n" + String(flatpakInfoProcess.stderr.text || "")
            );
            flatpakProbeSucceeded = exitCode === 0;
            flatpakProbeFinished = true;
            Logger.i("ScreenRecorder", "Flatpak codecs: " + (flatpakCodecs.join(", ") || "none"));
        }
    }

    IpcHandler {
        target: "plugin:screen-recorder"

        function toggle() {
            root.toggleRecording();
        }

        function start() {
            if (!root.isRecording && !root.isPending) {
                root.startRecording();
            }
        }

        function stop() {
            if (root.isRecording || root.isPending) {
                root.stopRecording();
            }
        }

        function toggleReplay() {
            root.toggleReplay();
        }

        function startReplay() {
            if (!root.isReplaying && !root.isReplayPending) {
                root.startReplay();
            }
        }

        function stopReplay() {
            if (root.isReplaying || root.isReplayPending) {
                root.stopReplay();
            }
        }

        function saveReplay() {
            if (root.isReplaying) {
                root.saveReplay();
            }
        }
    }

    // Settings shortcuts
    readonly property var cfg: pluginApi?.pluginSettings || ({})
    readonly property var defaults: pluginApi?.manifest?.metadata?.defaultSettings || ({})
    readonly property bool hideInactive: cfg.hideInactive ?? defaults.hideInactive ?? false
    readonly property string directory: cfg.directory ?? defaults.directory ?? ""
    readonly property string filenamePattern: cfg.filenamePattern ?? defaults.filenamePattern ?? "recording_yyyyMMdd_HHmmss"
    readonly property string frameRate: cfg.frameRate ?? defaults.frameRate ?? "60"
    readonly property string customFrameRate: cfg.customFrameRate ?? defaults.customFrameRate ?? "60"
    readonly property string frameRateMode: cfg.frameRateMode ?? defaults.frameRateMode ?? "vfr"
    readonly property string audioCodec: cfg.audioCodec ?? defaults.audioCodec ?? "aac"
    readonly property string videoCodec: cfg.videoCodec ?? defaults.videoCodec ?? "h264"
    readonly property string container: cfg.container ?? defaults.container ?? "mp4"
    readonly property string backend: cfg.backend ?? defaults.backend ?? "auto"
    readonly property string postProcessing: cfg.postProcessing ?? defaults.postProcessing ?? "none"
    readonly property string quality: cfg.quality ?? defaults.quality ?? "very_high"
    readonly property string colorRange: cfg.colorRange ?? defaults.colorRange ?? "limited"
    readonly property bool showCursor: cfg.showCursor ?? defaults.showCursor ?? true
    readonly property bool copyToClipboard: cfg.copyToClipboard ?? defaults.copyToClipboard ?? false
    readonly property string audioSource: cfg.audioSource ?? defaults.audioSource ?? "default_output"
    readonly property string videoSource: cfg.videoSource ?? defaults.videoSource ?? "portal"
    readonly property string resolution: cfg.resolution ?? defaults.resolution ?? "original"
    readonly property bool restorePortalSession: cfg.restorePortalSession ?? defaults.restorePortalSession ?? false

    // Replay settings shortcuts
    readonly property bool replayEnabled: cfg.replayEnabled ?? defaults.replayEnabled ?? false
    readonly property string replayDuration: cfg.replayDuration ?? defaults.replayDuration ?? "30"
    readonly property string customReplayDuration: cfg.customReplayDuration ?? defaults.customReplayDuration ?? "30"
    readonly property string replayStorage: cfg.replayStorage ?? defaults.replayStorage ?? "ram"

    readonly property var codecResolutionLimits: ({
            "h264": "4096x4096"
        })

    function effectiveResolution(codec) {
        if (resolution !== "original") {
            return resolution;
        }

        var maxResolution = codecResolutionLimits[codec];
        return maxResolution || "original";
    }

    function probeState(installed, finished, succeeded) {
        if (!installed || !finished) {
            return "pending";
        }
        return succeeded ? "succeeded" : "failed";
    }

    function backendInfo(backendName) {
        if (backendName === "flatpak") {
            return {
                "installed": flatpakInstalled,
                "probeState": probeState(flatpakInstalled, flatpakProbeFinished, flatpakProbeSucceeded),
                "codecs": flatpakCodecs
            };
        }
        return {
            "installed": nativeInstalled,
            "probeState": probeState(nativeInstalled, nativeProbeFinished, nativeProbeSucceeded),
            "codecs": nativeCodecs
        };
    }

    function refreshBackendCapabilities() {
        if (isRecording || isPending || isReplaying || isReplayPending
                || backendChecker.running || nativeInfoProcess.running || flatpakInfoProcess.running) {
            return;
        }

        backendCheckFinished = false;
        nativeProbeFinished = false;
        nativeProbeSucceeded = false;
        nativeCodecs = [];
        flatpakProbeFinished = false;
        flatpakProbeSucceeded = false;
        flatpakCodecs = [];
        warnedPresetDegradations = ({});
        backendChecker.exec({ "command": backendChecker.command });
    }

    function selectBackend(preference, codec) {
        return RecorderUtils.selectBackend(
            preference,
            codec,
            backendInfo("native"),
            backendInfo("flatpak")
        );
    }

    function codecOptionsForBackend(preference) {
        const codecs = RecorderUtils.codecsForBackend(
            preference,
            backendInfo("native"),
            backendInfo("flatpak")
        );
        return codecs.map(codec => ({
            "key": codec,
            "name": codec.replace("h264", "H.264")
                         .replace("hevc", "HEVC")
                         .replace("av1", "AV1")
                         .replace("vp8", "VP8")
                         .replace("vp9", "VP9")
                         .replace("_hdr", " HDR")
                         .replace("_10bit", " 10-bit")
        }));
    }

    function backendStatus(preference, codec) {
        if (!backendCheckFinished) {
            return "detecting";
        }
        const result = selectBackend(preference, codec);
        if (result.error === "probe-pending") {
            return "detecting";
        }
        return result.error || result.warning || "ready";
    }

    function showBackendError(error, codec) {
        if (error === "not-installed") {
            ToastService.showError(
                pluginApi?.tr(backend === "auto" ? "messages.not-installed" : "settings.backend.status"),
                pluginApi?.tr(backend === "auto" ? "messages.not-installed-desc" : "settings.backend.not-installed")
            );
        } else if (error === "probe-pending") {
            ToastService.showNotice(pluginApi?.tr("messages.detecting-backends"));
        } else if (codec === "h264") {
            ToastService.showError(pluginApi?.tr("messages.h264-unavailable"), pluginApi?.tr("messages.h264-unavailable-desc"));
        } else {
            ToastService.showError(
                pluginApi?.tr("messages.codec-unavailable", { "codec": codec }),
                pluginApi?.tr("messages.codec-unavailable-desc")
            );
        }
    }

    function effectivePreset() {
        return RecorderUtils.derivePreset({
            "videoCodec": videoCodec,
            "audioCodec": audioCodec,
            "colorRange": colorRange,
            "frameRateMode": frameRateMode,
            "container": container,
            "postProcessing": postProcessing
        });
    }

    function resolveBackendAndCodec(codec) {
        const result = selectBackend(backend, codec);
        if (result.backend) {
            if (result.warning === "probe-failed") {
                ToastService.showWarning(
                    pluginApi?.tr("messages.codec-probe-failed"),
                    pluginApi?.tr("messages.codec-probe-failed-desc")
                );
            }
            return { "backend": result.backend, "codec": codec };
        }

        if (result.error === "unsupported-codec" && effectivePreset() !== "custom") {
            const fallback = RecorderUtils.fallbackSelection(
                backend,
                backendInfo("native"),
                backendInfo("flatpak"),
                videoSource === "screen" || videoSource === "focused-monitor"
            );
            if (fallback.backend) {
                if (RecorderUtils.markPresetDegradationWarning(
                        warnedPresetDegradations, fallback.backend, codec, fallback.codec)) {
                    ToastService.showWarning(
                        pluginApi?.tr("messages.preset-degraded"),
                        pluginApi?.tr("messages.preset-degraded-desc", {
                            "codec": fallback.codec,
                            "backend": fallback.backend === "flatpak" ? "Flatpak" : pluginApi?.tr("settings.backend.native")
                        })
                    );
                }
                return fallback;
            }
        }

        showBackendError(result.error, codec);
        return { "backend": "", "codec": "" };
    }

    function buildTooltip() {
        if (!backendCheckFinished) {
            return pluginApi?.tr("messages.detecting-backends");
        }
        if (!isAvailable) {
            return pluginApi?.tr("messages.not-installed");
        }

        if (isPending) {
            return pluginApi?.tr("messages.started");
        }

        if (isRecording) {
            return pluginApi?.tr("messages.stop-recording");
        }

        if (isReplaying) {
            return pluginApi?.tr("messages.replay-active");
        }

        const backendResult = selectBackend(backend, videoCodec);
        if (!backendResult.backend && backendResult.error === "not-installed") {
            return pluginApi?.tr("settings.backend.not-installed");
        }
        if (!backendResult.backend && backendResult.error === "unsupported-codec") {
            return pluginApi?.tr("messages.codec-unavailable", { "codec": videoCodec });
        }
        return pluginApi?.tr("messages.start-recording");
    }

    // Start or Stop recording
    function toggleRecording() {
        (isRecording || isPending) ? stopRecording() : startRecording();
    }

    // Open recording file
    function openFile(path) {
        if (!path) {
            return;
        }
        Quickshell.execDetached(["xdg-open", path]);
    }

    // Copy file to clipboard as file reference
    function copyFileToClipboard(filePath) {
        if (!filePath) {
            return;
        }
        // Convert path to file:// URI format for copying as file reference
        const fileUri = RecorderUtils.fileUri(filePath);
        copyToClipboardProcess.exec({
            "command": ["wl-copy", "--type", "text/uri-list", fileUri]
        });
    }

    // Start screen recording
    function startRecording() {
        if (!backendCheckFinished) {
            ToastService.showNotice(pluginApi?.tr("messages.detecting-backends"));
            return;
        }
        if (!isAvailable) {
            ToastService.showError(pluginApi?.tr("messages.not-installed"), pluginApi?.tr("messages.not-installed-desc"));
            return;
        }
        if (isRecording || isPending) {
            return;
        }

        if (backendStatus(backend, videoCodec) === "detecting") {
            ToastService.showNotice(pluginApi?.tr("messages.detecting-backends"));
            return;
        }

        const selection = resolveBackendAndCodec(videoCodec);
        if (!selection.backend) {
            return;
        }
        if (postProcessing === "remux-mp4" && (!ffmpegAvailable || !ffprobeAvailable)) {
            ToastService.showError(pluginApi?.tr("messages.post-process-tools-missing"), pluginApi?.tr("messages.post-process-tools-missing-desc"));
            return;
        }

        activeRecordingBackend = selection.backend;
        activeRecordingCodec = selection.codec;
        activeRecordingNeedsRemux = postProcessing === "remux-mp4";
        recordingStopRequested = false;
        isPending = true;
        hasActiveRecording = false;

        // Close any opened panel
        if ((PanelService.openedPanel !== null) && !PanelService.openedPanel.isClosing) {
            PanelService.openedPanel.close();
        }

        // First, ensure xdg-desktop-portal and a compositor portal are running
        portalCheckProcess.exec({
            "command": ["sh", "-c", "pidof xdg-desktop-portal >/dev/null 2>&1 && (pidof xdg-desktop-portal-wlr >/dev/null 2>&1 || pidof xdg-desktop-portal-hyprland >/dev/null 2>&1 || pidof xdg-desktop-portal-gnome >/dev/null 2>&1 || pidof xdg-desktop-portal-kde >/dev/null 2>&1)"]
        });
    }

    function expandFilenamePattern(pattern, outputContainer) {
        var now = new Date();

        // Known Qt date/time format tokens sorted by length (longest first to match greedily)
        var tokens = ['unix', 'MMMM', 'dddd', 'yyyy', 'MMM', 'ddd', 'zzz', 'HH', 'hh', 'mm', 'ss', 'yy', 'MM', 'dd', 'AP', 'ap', 'M', 'd', 'H', 'h', 'm', 's', 'z', 'A', 'a', 't'];

        // Escape literal text by wrapping non-token sequences in single quotes
        var escaped = "";
        var i = 0;
        var literalBuffer = "";

        while (i < pattern.length) {
            var matched = false;

            // Try to match each token at current position (longest first)
            for (var j = 0; j < tokens.length; j++) {
                var token = tokens[j];
                if (pattern.substr(i, token.length) === token) {
                    // Check if this is a single-letter token that might be part of a word
                    // Only match single letters if they're preceded/followed by non-letter or another token
                    if (token.length === 1) {
                        var prevChar = i > 0 ? pattern[i - 1] : "";
                        var nextChar = i + 1 < pattern.length ? pattern[i + 1] : "";
                        // If surrounded by letters, it's probably part of a word, not a token
                        if ((prevChar.match(/[a-zA-Z]/) || nextChar.match(/[a-zA-Z]/))) {
                            continue; // Skip this token match, treat as literal
                        }
                    }

                    // Flush any accumulated literal text
                    if (literalBuffer) {
                        escaped += "'" + literalBuffer + "'";
                        literalBuffer = "";
                    }

                    if (token === 'unix') {
                        // Replace 'unix' token with the actual timestamp literal
                        // Do not wrap in quotes to avoid creating '' sequences which are interpreted as escaped quotes
                        escaped += Math.floor(now.getTime() / 1000);
                    } else {
                        // Add other tokens as-is
                        escaped += token;
                    }

                    i += token.length;
                    matched = true;
                    break;
                }
            }

            if (!matched) {
                // Character is not part of a token, add to literal buffer
                literalBuffer += pattern[i];
                i++;
            }
        }

        // Flush any remaining literal text
        if (literalBuffer) {
            escaped += "'" + literalBuffer + "'";
        }

        // Use Qt's I18n.locale.toString for proper date/time formatting
        var expanded = I18n.locale.toString(now, escaped);
        return expanded + "." + outputContainer;
    }

    function launchRecorder() {
        // If focused-monitor is selected, detect monitor first
        if (videoSource === "focused-monitor" && CompositorService.isHyprland) {
            var script = 'set -euo pipefail\n' + 'pos=$(hyprctl cursorpos)\n' + 'cx=${pos%,*}; cy=${pos#*,}\n' + 'mon=$(hyprctl monitors -j | jq -r --argjson cx "$cx" --argjson cy "$cy" ' + "'.[] | select(($cx>=.x) and ($cx<(.x+.width)) and ($cy>=.y) and ($cy<(.y+.height))) | .name' " + '| head -n1)\n' + '[ -n "${mon:-}" ] || { echo "MONITOR_NOT_FOUND"; exit 1; }\n' + 'use_prime=0\n' + 'for v in /sys/class/drm/card*/device/vendor; do\n' + '  [ -f "$v" ] || continue\n' + '  if grep -qi "0x10de" "$v"; then\n' + '    card="$(basename "$(dirname "$(dirname "$v")")")"\n' + '    [ -e "/sys/class/drm/${card}-${mon}" ] && use_prime=1 && break\n' + '  fi\n' + 'done\n' + 'echo "${mon}:${use_prime}"';
            monitorDetectProcess.exec({
                "command": ["sh", "-c", script]
            });
            return;
        }

        launchRecorderWithSource(videoSource, false);
    }

    function launchRecorderWithSource(source, primeRun) {
        const recordingContainer = RecorderUtils.recordingContainer(
            container,
            activeRecordingNeedsRemux ? "remux-mp4" : "none"
        );
        var pattern = filenamePattern || "recording_yyyyMMdd_HHmmss";
        var filename = expandFilenamePattern(pattern, recordingContainer);
        var videoDir = Settings.preprocessPath(directory);
        if (!videoDir) {
            videoDir = Quickshell.env("HOME") + "/Videos";
        }
        if (videoDir && !videoDir.endsWith("/")) {
            videoDir += "/";
        }
        outputPath = videoDir + filename;

        var actualFrameRate = (frameRate === "custom") ? customFrameRate : frameRate;
        var command = RecorderUtils.buildRecorderCommand({
            "backend": activeRecordingBackend,
            "primeRun": primeRun,
            "source": source,
            "container": container,
            "postProcessing": activeRecordingNeedsRemux ? "remux-mp4" : "none",
            "frameRate": actualFrameRate,
            "frameRateMode": frameRateMode,
            "videoCodec": activeRecordingCodec,
            "audioCodec": audioCodec,
            "audioSource": audioSource,
            "quality": quality,
            "showCursor": showCursor,
            "colorRange": colorRange,
            "resolution": effectiveResolution(activeRecordingCodec),
            "restorePortalSession": restorePortalSession,
            "output": outputPath
        });

        // Use Process to monitor it and read stderr
        recorderProcess.exec({
            "command": command
        });

        // Start monitoring - if process ends quickly, it was likely cancelled
        pendingTimer.running = true;
    }

    // Stop recording
    function stopRecording() {
        if (!isRecording && !isPending) {
            return;
        }

        ToastService.showNotice(pluginApi.tr("messages.stopping"), outputPath, "video");

        if (recorderProcess.running) {
            recordingStopRequested = true;
            recorderProcess.signal(2);
        }

        isRecording = false;
        isPending = false;
        pendingTimer.running = false;
        monitorTimer.running = false;
        // Just in case, force kill after 3 seconds
        killTimer.running = true;
    }

    // Helper function to truncate text for toast display
    function truncateForToast(text, maxLength = 128) {
        if (text.length <= maxLength)
            return text;
        return text.substring(0, maxLength) + "…";
    }

    // Helper function to check if output indicates user cancellation
    function isCancelledByUser(stdoutText, stderrText) {
        const stdout = String(stdoutText || "").toLowerCase();
        const stderr = String(stderrText || "").toLowerCase();
        const combined = stdout + " " + stderr;
        return combined.includes("canceled by") || combined.includes("cancelled by") || combined.includes("canceled by user") || combined.includes("cancelled by user") || combined.includes("canceled by the user") || combined.includes("cancelled by the user");
    }

    function notifySaved(path, replay) {
        outputPath = path;
        ToastService.showNotice(
            pluginApi?.tr(replay ? "messages.replay-saved" : "messages.saved"),
            path,
            "video",
            3000,
            pluginApi?.tr("messages.open-file"),
            () => openFile(path)
        );
        if (copyToClipboard) {
            copyFileToClipboard(path);
        }
    }

    function handleSuccessfulOutput(path, needsRemux, replay) {
        if (needsRemux) {
            enqueueRemux(path, replay);
        } else {
            notifySaved(path, replay);
        }
    }

    function showRecorderFailure(titleKey, filteredError, codec) {
        const errorText = String(filteredError || "");
        if (codec === "h264" && errorText.toLowerCase().includes("not supported")) {
            ToastService.showError(pluginApi?.tr("messages.h264-unavailable"), pluginApi?.tr("messages.h264-unavailable-desc"));
            return;
        }
        ToastService.showError(
            pluginApi?.tr(titleKey),
            errorText ? truncateForToast(errorText) : pluginApi?.tr("messages.failed-general")
        );
        if (errorText) {
            Logger.e("ScreenRecorder", errorText);
        }
    }

    // Process to run and monitor gpu-screen-recorder
    Process {
        id: recorderProcess
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (exitCode, exitStatus) {
            const stdout = String(recorderProcess.stdout.text || "").trim();
            const stderr = String(recorderProcess.stderr.text || "").trim();
            const wasCancelled = isCancelledByUser(stdout, stderr);
            const wasPending = isPending && !hasActiveRecording;
            const wasActive = hasActiveRecording || recordingStopRequested;

            isPending = false;
            isRecording = false;
            pendingTimer.running = false;
            monitorTimer.running = false;
            killTimer.running = false;
            hasActiveRecording = false;
            recordingStopRequested = false;

            if (wasPending) {
                // Process ended while we were pending - likely cancelled or error
                // If it failed to start, show a clear error toast with stderr
                // But don't show error if user intentionally cancelled via portal
                if (exitCode !== 0) {
                    const filteredError = filterStderr(stderr);
                    if (filteredError.length > 0 && !wasCancelled) {
                        showRecorderFailure("messages.failed-start", filteredError, activeRecordingCodec);
                    } else if (!wasCancelled) {
                        showRecorderFailure("messages.failed-start", "", activeRecordingCodec);
                    }
                }
            } else if (wasActive) {
                // Process ended normally while recording
                if (exitCode === 0) {
                    handleSuccessfulOutput(outputPath, activeRecordingNeedsRemux, false);
                } else {
                    // Don't show error if user intentionally cancelled
                    const filteredError = filterStderr(stderr);
                    if (!wasCancelled) {
                        if (filteredError.length > 0) {
                            showRecorderFailure("messages.failed-start", filteredError, activeRecordingCodec);
                        } else if (exitCode !== 0) {
                            showRecorderFailure("messages.failed-start", "", activeRecordingCodec);
                        }
                    }
                }
            }

            activeRecordingBackend = "";
            activeRecordingCodec = "";
            activeRecordingNeedsRemux = false;
        }
    }

    // Pre-flight check for xdg-desktop-portal
    Process {
        id: portalCheckProcess
        onExited: function (exitCode, exitStatus) {
            if (exitCode === 0 && isPending) {
                // Portals available, proceed to launch
                launchRecorder();
            } else if (isPending) {
                isPending = false;
                hasActiveRecording = false;
                activeRecordingBackend = "";
                activeRecordingCodec = "";
                activeRecordingNeedsRemux = false;
                ToastService.showError(pluginApi.tr("messages.no-portals"), pluginApi.tr("messages.no-portals-desc"));
            }
        }
    }

    // Detect focused monitor on Hyprland
    Process {
        id: monitorDetectProcess
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (exitCode, exitStatus) {
            if (!isPending) {
                return;
            }
            const output = String(monitorDetectProcess.stdout.text || "").trim();

            if (exitCode !== 0 || output === "MONITOR_NOT_FOUND" || !output) {
                isPending = false;
                hasActiveRecording = false;
                activeRecordingBackend = "";
                activeRecordingCodec = "";
                activeRecordingNeedsRemux = false;
                ToastService.showError(pluginApi.tr("messages.failed-start"), pluginApi.tr("messages.monitor-not-found"));
                return;
            }

            // Parse "MONITOR_NAME:USE_PRIME" format
            const parts = output.split(":");
            const monitorName = parts[0];
            const primeRun = parts.length > 1 && parts[1] === "1";

            detectedMonitor = monitorName;
            usePrimeRun = primeRun;

            Logger.i("ScreenRecorder", "Detected monitor: " + monitorName + (primeRun ? " (prime-run)" : ""));
            launchRecorderWithSource(monitorName, primeRun);
        }
    }

    // Process to copy file to clipboard
    Process {
        id: copyToClipboardProcess
        onExited: function (exitCode, exitStatus) {
            if (exitCode !== 0) {
                Logger.e("ScreenRecorder", "Failed to copy file to clipboard, exit code:", exitCode);
            }
        }
    }

    // Remux jobs are serialized so rapid replay saves cannot reuse a Process.
    function enqueueRemux(sourcePath, replay) {
        ToastService.showNotice(pluginApi?.tr("messages.post-processing"), sourcePath, "video");
        const jobs = remuxQueue.slice();
        jobs.push({
            "sourcePath": sourcePath,
            "outputPath": RecorderUtils.replaceExtension(sourcePath, "mp4"),
            "replay": replay
        });
        remuxQueue = jobs;
        startNextRemux();
    }

    function startNextRemux() {
        if (currentRemuxJob || remuxQueue.length === 0) {
            return;
        }

        currentRemuxJob = remuxQueue[0];
        remuxQueue = remuxQueue.slice(1);
        currentRemuxExitCode = -1;

        if (!ffmpegAvailable || !ffprobeAvailable) {
            failCurrentRemux(pluginApi?.tr("messages.post-process-tools-missing-desc"));
            return;
        }

        remuxProcess.exec({
            "command": RecorderUtils.buildRemuxCommand(
                currentRemuxJob.sourcePath,
                currentRemuxJob.outputPath
            )
        });
    }

    function failCurrentRemux(detail) {
        if (!currentRemuxJob) {
            return;
        }
        Logger.e("ScreenRecorder", "MP4 remux failed for " + currentRemuxJob.sourcePath + ": " + detail);
        ToastService.showError(
            pluginApi?.tr("messages.post-process-failed"),
            pluginApi?.tr("messages.post-process-failed-desc", { "path": currentRemuxJob.sourcePath })
        );
        currentRemuxJob = null;
        currentRemuxExitCode = -1;
        remuxNextTimer.restart();
    }

    function finishCurrentRemux() {
        if (!currentRemuxJob) {
            return;
        }
        const finishedJob = currentRemuxJob;
        currentRemuxJob = null;
        currentRemuxExitCode = -1;
        notifySaved(finishedJob.outputPath, finishedJob.replay);
        remuxNextTimer.restart();
    }

    Process {
        id: remuxProcess
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (exitCode) {
            if (!currentRemuxJob) {
                return;
            }
            currentRemuxExitCode = exitCode;
            if (exitCode !== 0) {
                failCurrentRemux(truncateForToast(String(remuxProcess.stderr.text || "").trim()));
                return;
            }
            remuxValidationProcess.exec({
                "command": RecorderUtils.buildValidationCommand(currentRemuxJob.outputPath)
            });
        }
    }

    Process {
        id: remuxValidationProcess
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function (exitCode) {
            if (!currentRemuxJob) {
                return;
            }
            if (!RecorderUtils.shouldRemoveRemuxSource(currentRemuxExitCode, exitCode, remuxValidationProcess.stdout.text)) {
                const detail = String(remuxValidationProcess.stderr.text || "").trim()
                    || pluginApi?.tr("messages.post-process-validation-failed");
                failCurrentRemux(detail);
                return;
            }

            // Only validation success reaches this deletion. All failure paths
            // leave the original MKV and any partial MP4 untouched.
            remuxCleanupProcess.exec({
                "command": ["rm", "--", currentRemuxJob.sourcePath]
            });
        }
    }

    Process {
        id: remuxCleanupProcess
        stderr: StdioCollector {}
        onExited: function (exitCode) {
            if (exitCode !== 0) {
                Logger.w("ScreenRecorder", "MP4 validated but the MKV could not be removed: " + String(remuxCleanupProcess.stderr.text || "").trim());
            }
            finishCurrentRemux();
        }
    }

    Timer {
        id: remuxNextTimer
        interval: 0
        repeat: false
        onTriggered: startNextRemux()
    }

    Timer {
        id: pendingTimer
        interval: 2000 // Wait 2 seconds to see if process stays alive
        running: false
        repeat: false
        onTriggered: {
            if (isPending && recorderProcess.running) {
                // Process is still running after 2 seconds - assume recording started successfully
                isPending = false;
                isRecording = true;
                hasActiveRecording = true;
                monitorTimer.running = true;
            } else if (isPending) {
                // Process not running anymore - was cancelled or failed
                isPending = false;
            }
        }
    }

    // Monitor timer to periodically check if we're still recording
    Timer {
        id: monitorTimer
        interval: 2000
        running: false
        repeat: true
        onTriggered: {
            if (!recorderProcess.running && isRecording) {
                isRecording = false;
                running = false;
            }
        }
    }

    Timer {
        id: killTimer
        interval: 3000
        running: false
        repeat: false
        onTriggered: {
            if (recorderProcess.running) {
                recorderProcess.signal(9);
            }
        }
    }

    // ─── Replay Buffer ───────────────────────────────────────────────────

    function toggleReplay() {
        (isReplaying || isReplayPending) ? stopReplay() : startReplay();
    }

    function startReplay() {
        if (!backendCheckFinished) {
            ToastService.showNotice(pluginApi?.tr("messages.detecting-backends"));
            return;
        }
        if (!isAvailable) {
            ToastService.showError(pluginApi?.tr("messages.not-installed"), pluginApi?.tr("messages.not-installed-desc"));
            return;
        }
        if (isReplaying || isReplayPending) return;
        if (!replayEnabled) return;

        if (backendStatus(backend, videoCodec) === "detecting") {
            ToastService.showNotice(pluginApi?.tr("messages.detecting-backends"));
            return;
        }

        const selection = resolveBackendAndCodec(videoCodec);
        if (!selection.backend) return;
        if (postProcessing === "remux-mp4" && (!ffmpegAvailable || !ffprobeAvailable)) {
            ToastService.showError(pluginApi?.tr("messages.post-process-tools-missing"), pluginApi?.tr("messages.post-process-tools-missing-desc"));
            return;
        }

        activeReplayBackend = selection.backend;
        activeReplayCodec = selection.codec;
        activeReplayNeedsRemux = postProcessing === "remux-mp4";
        isReplayPending = true;

        replayPortalCheckProcess.exec({
            "command": ["sh", "-c", "pidof xdg-desktop-portal >/dev/null 2>&1 && (pidof xdg-desktop-portal-wlr >/dev/null 2>&1 || pidof xdg-desktop-portal-hyprland >/dev/null 2>&1 || pidof xdg-desktop-portal-gnome >/dev/null 2>&1 || pidof xdg-desktop-portal-kde >/dev/null 2>&1)"]
        });
    }

    function launchReplay() {
        // If focused-monitor is selected, detect monitor first
        if (videoSource === "focused-monitor" && CompositorService.isHyprland) {
            var script = 'set -euo pipefail\n' + 'pos=$(hyprctl cursorpos)\n' + 'cx=${pos%,*}; cy=${pos#*,}\n' + 'mon=$(hyprctl monitors -j | jq -r --argjson cx "$cx" --argjson cy "$cy" ' + "'.[] | select(($cx>=.x) and ($cx<(.x+.width)) and ($cy>=.y) and ($cy<(.y+.height))) | .name' " + '| head -n1)\n' + '[ -n "${mon:-}" ] || { echo "MONITOR_NOT_FOUND"; exit 1; }\n' + 'use_prime=0\n' + 'for v in /sys/class/drm/card*/device/vendor; do\n' + '  [ -f "$v" ] || continue\n' + '  if grep -qi "0x10de" "$v"; then\n' + '    card="$(basename "$(dirname "$(dirname "$v")")")"\n' + '    [ -e "/sys/class/drm/${card}-${mon}" ] && use_prime=1 && break\n' + '  fi\n' + 'done\n' + 'echo "${mon}:${use_prime}"';
            replayMonitorDetectProcess.exec({
                "command": ["sh", "-c", script]
            });
            return;
        }

        launchReplayWithSource(videoSource, false);
    }

    function launchReplayWithSource(source, primeRun) {
        var videoDir = Settings.preprocessPath(directory);
        if (!videoDir) {
            videoDir = Quickshell.env("HOME") + "/Videos";
        }
        // Ensure directory ends with / for gpu-screen-recorder
        if (videoDir && !videoDir.endsWith("/")) {
            videoDir += "/";
        }

        var actualDuration = (replayDuration === "custom") ? customReplayDuration : replayDuration;
        var actualFrameRate = (frameRate === "custom") ? customFrameRate : frameRate;
        var command = RecorderUtils.buildRecorderCommand({
            "backend": activeReplayBackend,
            "primeRun": primeRun,
            "source": source,
            "container": container,
            "postProcessing": activeReplayNeedsRemux ? "remux-mp4" : "none",
            "frameRate": actualFrameRate,
            "frameRateMode": frameRateMode,
            "videoCodec": activeReplayCodec,
            "audioCodec": audioCodec,
            "audioSource": audioSource,
            "quality": quality,
            "showCursor": showCursor,
            "colorRange": colorRange,
            "resolution": effectiveResolution(activeReplayCodec),
            "restorePortalSession": restorePortalSession,
            "replayDuration": actualDuration,
            "replayStorage": replayStorage,
            "output": videoDir
        });

        replayProcess.exec({
            "command": command
        });

        replayPendingTimer.running = true;
    }

    function stopReplay() {
        if (!isReplaying && !isReplayPending) return;

        // Send SIGINT only to the process owned by this plugin instance.
        if (replayProcess.running) {
            replayProcess.signal(2);
        } else {
            activeReplayBackend = "";
            activeReplayCodec = "";
            activeReplayNeedsRemux = false;
        }

        isReplaying = false;
        isReplayPending = false;
        replayPendingTimer.running = false;
        replayMonitorTimer.running = false;

        ToastService.showNotice(pluginApi.tr("messages.replay-stopped"), "", "info");

        // Force kill after 3 seconds, just in case
        replayKillTimer.running = true;
    }

    function saveReplay() {
        if (!isReplaying) return;

        // Send SIGUSR1 only to the process owned by this plugin instance.
        replayProcess.signal(10);
    }

    // Replay Process
    Process {
        id: replayProcess
        stdout: SplitParser {
            onRead: data => {
                // gpu-screen-recorder outputs the saved file path to stdout on each SIGUSR1 save
                var savedPath = String(data).trim();
                if (savedPath && savedPath.length > 0 && !savedPath.startsWith("GPU_SCREEN_RECORDER")) {
                    handleSuccessfulOutput(savedPath, activeReplayNeedsRemux, true);
                }
            }
        }
        stderr: StdioCollector {}
        onExited: function(exitCode, exitStatus) {
            const stderr = String(replayProcess.stderr.text || "").trim();
            const wasCancelled = isCancelledByUser("", stderr);
            const filteredError = filterStderr(stderr);

            if (isReplayPending) {
                isReplayPending = false;
                replayPendingTimer.running = false;

                if (exitCode !== 0 && filteredError.length > 0 && !wasCancelled) {
                    showRecorderFailure("messages.replay-failed", filteredError, activeReplayCodec);
                }
            } else if (isReplaying) {
                isReplaying = false;
                replayMonitorTimer.running = false;

                if (exitCode !== 0 && !wasCancelled) {
                    if (filteredError.length > 0) {
                        showRecorderFailure("messages.replay-failed", filteredError, activeReplayCodec);
                    }
                }
            }
            activeReplayBackend = "";
            activeReplayCodec = "";
            activeReplayNeedsRemux = false;
        }
    }

    // Filter stderr to only include actual errors (starting with gsr error: or gsr fatal:)
    function filterStderr(text) {
        if (!text) return "";
        const lines = text.split("\n");
        const errorLines = lines.filter(line => {
            const lower = line.toLowerCase();
            if (lower.includes("gsr info:") || lower.includes("gsr notice:") || lower.includes("(error: none)")) return false;
            return lower.includes("gsr error:") || lower.includes("gsr fatal:") || lower.includes("failed to") || lower.includes("error:");
        });
        if (errorLines.length === 0) return "";
        return errorLines.join("\n").trim();
    }

    // Portal check for replay
    Process {
        id: replayPortalCheckProcess
        onExited: function(exitCode, exitStatus) {
            if (exitCode === 0 && isReplayPending) {
                launchReplay();
            } else if (isReplayPending) {
                isReplayPending = false;
                activeReplayBackend = "";
                activeReplayCodec = "";
                activeReplayNeedsRemux = false;
                ToastService.showError(pluginApi.tr("messages.no-portals"), pluginApi.tr("messages.no-portals-desc"));
            }
        }
    }

    // Monitor detection for replay on Hyprland
    Process {
        id: replayMonitorDetectProcess
        stdout: StdioCollector {}
        stderr: StdioCollector {}
        onExited: function(exitCode, exitStatus) {
            if (!isReplayPending) {
                return;
            }
            const output = String(replayMonitorDetectProcess.stdout.text || "").trim();

            if (exitCode !== 0 || output === "MONITOR_NOT_FOUND" || !output) {
                isReplayPending = false;
                activeReplayBackend = "";
                activeReplayCodec = "";
                activeReplayNeedsRemux = false;
                ToastService.showError(pluginApi.tr("messages.replay-failed"), pluginApi.tr("messages.monitor-not-found"));
                return;
            }

            const parts = output.split(":");
            const monitorName = parts[0];
            const primeRun = parts.length > 1 && parts[1] === "1";

            Logger.i("ScreenRecorder", "Replay: Detected monitor: " + monitorName + (primeRun ? " (prime-run)" : ""));
            launchReplayWithSource(monitorName, primeRun);
        }
    }

    Timer {
        id: replayPendingTimer
        interval: 2000
        running: false
        repeat: false
        onTriggered: {
            if (root.isReplayPending && replayProcess.running) {
                root.isReplayPending = false;
                root.isReplaying = true;
                replayMonitorTimer.running = true;
                ToastService.showNotice(pluginApi.tr("messages.replay-started"), "", "info");
            } else if (root.isReplayPending) {
                root.isReplayPending = false;
            }
        }
    }

    Timer {
        id: replayMonitorTimer
        interval: 2000
        running: false
        repeat: true
        onTriggered: {
            if (!replayProcess.running && root.isReplaying) {
                root.isReplaying = false;
                running = false;
            }
        }
    }

    Timer {
        id: replayKillTimer
        interval: 3000
        running: false
        repeat: false
        onTriggered: {
            if (replayProcess.running) {
                replayProcess.signal(9);
            }
        }
    }

}
