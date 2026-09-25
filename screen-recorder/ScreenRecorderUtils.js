.pragma library

var flatpakAppId = "com.dec05eba.gpu_screen_recorder";

var knownVideoCodecs = [
    "h264",
    "hevc",
    "av1",
    "vp8",
    "vp9",
    "hevc_hdr",
    "av1_hdr",
    "hevc_10bit",
    "av1_10bit"
];

function parseSupportedCodecs(infoText) {
    var lines = String(infoText || "").split(/\r?\n/);
    var codecs = [];
    var inVideoCodecs = false;

    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].trim().toLowerCase();
        if (line === "section=video_codecs") {
            inVideoCodecs = true;
            continue;
        }
        if (inVideoCodecs && line.indexOf("section=") === 0) {
            break;
        }
        if (!inVideoCodecs || knownVideoCodecs.indexOf(line) === -1) {
            continue;
        }
        if (codecs.indexOf(line) === -1) {
            codecs.push(line);
        }
    }

    return codecs;
}

function backendSupports(backendInfo, codec) {
    return Boolean(backendInfo && backendInfo.installed && backendInfo.probeState === "succeeded"
                   && backendInfo.codecs && backendInfo.codecs.indexOf(codec) !== -1);
}

function backendCanAttempt(backendInfo) {
    return Boolean(backendInfo && backendInfo.installed
                   && backendInfo.probeState === "failed");
}

function selectBackend(preference, codec, nativeInfo, flatpakInfo) {
    var requested = ["auto", "native", "flatpak"].indexOf(preference) !== -1
        ? preference : "auto";

    if (requested !== "auto") {
        var selectedInfo = requested === "native" ? nativeInfo : flatpakInfo;
        if (!selectedInfo || !selectedInfo.installed) {
            return { "backend": "", "error": "not-installed" };
        }
        if (selectedInfo.probeState === "pending") {
            return { "backend": "", "error": "probe-pending" };
        }
        if (backendCanAttempt(selectedInfo)) {
            return { "backend": requested, "error": "", "warning": "probe-failed" };
        }
        if (!backendSupports(selectedInfo, codec)) {
            return { "backend": "", "error": "unsupported-codec" };
        }
        return { "backend": requested, "error": "" };
    }

    if (backendSupports(nativeInfo, codec)) {
        return { "backend": "native", "error": "" };
    }
    if (backendSupports(flatpakInfo, codec)) {
        return { "backend": "flatpak", "error": "" };
    }

    var anyInstalled = Boolean((nativeInfo && nativeInfo.installed)
                               || (flatpakInfo && flatpakInfo.installed));
    var probePending = Boolean((nativeInfo && nativeInfo.installed && nativeInfo.probeState === "pending")
                               || (flatpakInfo && flatpakInfo.installed && flatpakInfo.probeState === "pending"));
    if (!anyInstalled) {
        return { "backend": "", "error": "not-installed" };
    }
    if (probePending) {
        return { "backend": "", "error": "probe-pending" };
    }
    if (backendCanAttempt(nativeInfo)) {
        return { "backend": "native", "error": "", "warning": "probe-failed" };
    }
    if (backendCanAttempt(flatpakInfo)) {
        return { "backend": "flatpak", "error": "", "warning": "probe-failed" };
    }
    return { "backend": "", "error": "unsupported-codec" };
}

function codecsForBackend(preference, nativeInfo, flatpakInfo) {
    var available = [];
    var scopedBackends;
    if (preference === "native") {
        scopedBackends = [nativeInfo];
    } else if (preference === "flatpak") {
        scopedBackends = [flatpakInfo];
    } else {
        scopedBackends = [nativeInfo, flatpakInfo];
    }

    var hasFailedProbe = scopedBackends.some(function (backendInfo) {
        return backendInfo && backendInfo.installed
            && backendInfo.probeState === "failed";
    });
    if (hasFailedProbe) {
        return knownVideoCodecs.slice();
    }

    var addCodecs = function (backendInfo) {
        if (!backendInfo || !backendInfo.installed || backendInfo.probeState !== "succeeded") {
            return;
        }
        for (var i = 0; i < backendInfo.codecs.length; i++) {
            if (available.indexOf(backendInfo.codecs[i]) === -1) {
                available.push(backendInfo.codecs[i]);
            }
        }
    };

    for (var i = 0; i < scopedBackends.length; i++) {
        addCodecs(scopedBackends[i]);
    }

    return knownVideoCodecs.filter(function (codec) {
        return available.indexOf(codec) !== -1;
    });
}

function markPresetDegradationWarning(warnings, backend, requestedCodec, fallbackCodec) {
    var key = [backend, requestedCodec, fallbackCodec].join(":");
    if (warnings[key]) {
        return false;
    }
    warnings[key] = true;
    return true;
}

function presetValues(preset) {
    if (preset === "share-compatible") {
        return {
            "videoCodec": "h264",
            "audioCodec": "aac",
            "colorRange": "limited",
            "frameRateMode": "cfr",
            "container": "mp4",
            "postProcessing": "none"
        };
    }
    if (preset === "crash-safe") {
        return {
            "videoCodec": "h264",
            "audioCodec": "aac",
            "colorRange": "limited",
            "frameRateMode": "cfr",
            "container": "mkv",
            "postProcessing": "remux-mp4"
        };
    }
    if (preset === "efficient-archive") {
        return {
            "videoCodec": "av1",
            "audioCodec": "opus",
            "colorRange": "limited",
            "frameRateMode": "vfr",
            "container": "mkv",
            "postProcessing": "none"
        };
    }
    return null;
}

function derivePreset(settings) {
    var values = settings || {};
    var presets = ["share-compatible", "crash-safe", "efficient-archive"];
    var keys = ["videoCodec", "audioCodec", "colorRange", "frameRateMode", "container", "postProcessing"];

    for (var i = 0; i < presets.length; i++) {
        var preset = presetValues(presets[i]);
        var matches = true;
        for (var j = 0; j < keys.length; j++) {
            var key = keys[j];
            if (values[key] !== preset[key]) {
                matches = false;
                break;
            }
        }
        if (matches) {
            return presets[i];
        }
    }

    return "custom";
}

function fallbackSelection(preference, nativeInfo, flatpakInfo, allowHdr) {
    var backendOrder;
    if (preference === "native") {
        backendOrder = [{ "name": "native", "info": nativeInfo }];
    } else if (preference === "flatpak") {
        backendOrder = [{ "name": "flatpak", "info": flatpakInfo }];
    } else {
        backendOrder = [
            { "name": "native", "info": nativeInfo },
            { "name": "flatpak", "info": flatpakInfo }
        ];
    }

    for (var i = 0; i < backendOrder.length; i++) {
        var candidate = backendOrder[i];
        if (!candidate.info || !candidate.info.installed
                || candidate.info.probeState !== "succeeded") {
            continue;
        }
        var codecs = knownVideoCodecs.filter(function (codec) {
            return candidate.info.codecs.indexOf(codec) !== -1
                && (allowHdr || codec.indexOf("_hdr") === -1);
        });
        if (codecs.length > 0) {
            return { "backend": candidate.name, "codec": codecs[0] };
        }
    }

    return { "backend": "", "codec": "" };
}

function recordingContainer(container, postProcessing) {
    if (postProcessing === "remux-mp4") {
        return "mkv";
    }
    return container === "mkv" ? "mkv" : "mp4";
}

function recorderExecutable(backend) {
    if (backend === "flatpak") {
        // --file-forwarding is inherited from the previous implementation,
        // but without @@ markers Flatpak currently rewrites no arguments.
        return [
            "flatpak",
            "run",
            "--command=gpu-screen-recorder",
            "--file-forwarding",
            flatpakAppId
        ];
    }
    return ["gpu-screen-recorder"];
}

function buildRecorderCommand(options) {
    var command = recorderExecutable(options.backend);
    if (options.primeRun) {
        command.unshift("prime-run");
    }

    command.push("-w", String(options.source));
    command.push("-c", recordingContainer(options.container, options.postProcessing));
    command.push("-f", String(options.frameRate));
    command.push("-fm", String(options.frameRateMode));
    command.push("-k", String(options.videoCodec));

    if (options.audioSource && options.audioSource !== "none") {
        command.push("-ac", String(options.audioCodec));
        command.push("-a", options.audioSource === "both"
                     ? "default_output|default_input" : String(options.audioSource));
    }

    command.push("-q", String(options.quality));
    command.push("-cursor", options.showCursor ? "yes" : "no");
    command.push("-cr", String(options.colorRange));

    if (options.resolution && options.resolution !== "original") {
        command.push("-s", String(options.resolution));
    }
    if (options.restorePortalSession) {
        command.push("-restore-portal-session", "yes");
    }
    if (options.replayDuration) {
        command.push("-r", String(options.replayDuration));
        command.push("-replay-storage", String(options.replayStorage));
    }

    command.push("-o", String(options.output));
    return command;
}

function replaceExtension(path, extension) {
    var normalizedExtension = String(extension || "").replace(/^\./, "");
    var lastSlash = path.lastIndexOf("/");
    var lastDot = path.lastIndexOf(".");
    var stem = lastDot > lastSlash ? path.substring(0, lastDot) : path;
    return stem + "." + normalizedExtension;
}

function fileUri(path) {
    return "file://" + String(path).split("/").map(function (segment) {
        return encodeURIComponent(segment);
    }).join("/");
}

function buildRemuxCommand(sourcePath, outputPath) {
    return [
        "ffmpeg",
        "-nostdin",
        "-v", "error",
        "-n",
        "-i", String(sourcePath),
        "-map", "0",
        "-c", "copy",
        "-movflags", "+faststart",
        String(outputPath)
    ];
}

function buildValidationCommand(path) {
    return [
        "ffprobe",
        "-v", "error",
        "-show_entries", "format=format_name,duration,size",
        "-show_entries", "stream=codec_type,codec_name",
        "-of", "json",
        String(path)
    ];
}

function isValidRemuxProbe(probeText) {
    try {
        var data = JSON.parse(String(probeText || ""));
        var format = data.format || {};
        var streams = data.streams || [];
        var hasVideo = streams.some(function (stream) {
            return stream.codec_type === "video";
        });
        var formatNames = String(format.format_name || "").split(",");
        var isMp4 = formatNames.indexOf("mp4") !== -1
            || formatNames.indexOf("mov") !== -1;
        return hasVideo && isMp4
            && Number(format.duration) > 0
            && Number(format.size) > 0;
    } catch (error) {
        return false;
    }
}

function shouldRemoveRemuxSource(remuxExitCode, probeExitCode, probeText) {
    return remuxExitCode === 0
        && probeExitCode === 0
        && isValidRemuxProbe(probeText);
}
