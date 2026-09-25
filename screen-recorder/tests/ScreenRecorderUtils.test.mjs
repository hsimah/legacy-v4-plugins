import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const testDirectory = path.dirname(fileURLToPath(import.meta.url));
const pluginDirectory = path.join(testDirectory, "..");
const sourcePath = path.join(pluginDirectory, "ScreenRecorderUtils.js");
const source = fs.readFileSync(sourcePath, "utf8").replace(/^\.pragma library\s*/u, "");
const utils = {};
vm.createContext(utils);
vm.runInContext(source, utils, { filename: sourcePath });

const backend = (installed, probeState, codecs) => ({ installed, probeState, codecs });

test("parses only advertised video codecs from gpu-screen-recorder --info", () => {
    const info = [
        "section=system_info",
        "gsr_version|6.0.1",
        "section=video_codecs",
        "av1",
        "av1_hdr",
        "av1_10bit",
        "section=image_formats",
        "nv12"
    ].join("\n");

    assert.deepEqual(Array.from(utils.parseSupportedCodecs(info)), [
        "av1", "av1_hdr", "av1_10bit"
    ]);
});

test("auto backend prefers native when it supports the selected codec", () => {
    const result = utils.selectBackend(
        "auto",
        "h264",
        backend(true, "succeeded", ["h264", "av1"]),
        backend(true, "succeeded", ["h264"])
    );
    assert.equal(result.backend, "native");
});

test("auto backend selects Flatpak when native lacks the selected codec", () => {
    const result = utils.selectBackend(
        "auto",
        "h264",
        backend(true, "succeeded", ["av1"]),
        backend(true, "succeeded", ["h264", "av1"])
    );
    assert.equal(result.backend, "flatpak");
});

test("explicit backend never silently falls back", () => {
    const result = utils.selectBackend(
        "native",
        "h264",
        backend(true, "succeeded", ["av1"]),
        backend(true, "succeeded", ["h264"])
    );
    assert.equal(result.backend, "");
    assert.equal(result.error, "unsupported-codec");
});

test("a failed probe permits an automatic attempt with the installed backend", () => {
    const result = utils.selectBackend(
        "auto",
        "h264",
        backend(true, "failed", []),
        backend(false, "pending", [])
    );

    assert.equal(result.backend, "native");
    assert.equal(result.warning, "probe-failed");
});

test("a pending probe remains distinct from a failed probe", () => {
    const result = utils.selectBackend(
        "auto",
        "h264",
        backend(true, "pending", []),
        backend(false, "pending", [])
    );

    assert.equal(result.backend, "");
    assert.equal(result.error, "probe-pending");
});

test("auto prefers proven codec support over an unknown failed probe", () => {
    const result = utils.selectBackend(
        "auto",
        "h264",
        backend(true, "failed", []),
        backend(true, "succeeded", ["h264"])
    );

    assert.equal(result.backend, "flatpak");
});

test("codec choices are limited to codecs reported by the selected backend", () => {
    const native = backend(true, "succeeded", ["av1", "av1_hdr", "av1_10bit"]);
    const flatpak = backend(true, "succeeded", ["h264", "av1"]);

    assert.deepEqual(Array.from(utils.codecsForBackend("native", native, flatpak)), [
        "av1", "av1_hdr", "av1_10bit"
    ]);
    assert.deepEqual(Array.from(utils.codecsForBackend("auto", native, flatpak)), [
        "h264", "av1", "av1_hdr", "av1_10bit"
    ]);
});

test("codec choices include every known codec when the selected probe failed", () => {
    const codecs = utils.codecsForBackend(
        "native",
        backend(true, "failed", []),
        backend(false, "pending", [])
    );

    assert.deepEqual(Array.from(codecs), Array.from(utils.knownVideoCodecs));
});

test("a failed probe broadens codec choices when mixed with a successful probe", () => {
    const codecs = utils.codecsForBackend(
        "auto",
        backend(true, "succeeded", ["av1"]),
        backend(true, "failed", [])
    );

    assert.deepEqual(Array.from(codecs), Array.from(utils.knownVideoCodecs));
});

test("a failed backend outside an explicit preference does not broaden codec choices", () => {
    const codecs = utils.codecsForBackend(
        "native",
        backend(true, "succeeded", ["av1"]),
        backend(true, "failed", [])
    );

    assert.deepEqual(Array.from(codecs), ["av1"]);
});

test("presets select the intended share and archive formats", () => {
    assert.deepEqual({ ...utils.presetValues("share-compatible") }, {
        videoCodec: "h264",
        audioCodec: "aac",
        colorRange: "limited",
        frameRateMode: "cfr",
        container: "mp4",
        postProcessing: "none"
    });
    assert.deepEqual({ ...utils.presetValues("crash-safe") }, {
        videoCodec: "h264",
        audioCodec: "aac",
        colorRange: "limited",
        frameRateMode: "cfr",
        container: "mkv",
        postProcessing: "remux-mp4"
    });
    assert.deepEqual({ ...utils.presetValues("efficient-archive") }, {
        videoCodec: "av1",
        audioCodec: "opus",
        colorRange: "limited",
        frameRateMode: "vfr",
        container: "mkv",
        postProcessing: "none"
    });
});

test("derives custom for existing values that do not match a preset", () => {
    assert.equal(utils.derivePreset({
        videoCodec: "av1",
        audioCodec: "opus",
        colorRange: "limited",
        frameRateMode: "cfr",
        container: "mkv",
        postProcessing: "none"
    }), "custom");
});

test("derives the label from values that exactly match a preset", () => {
    assert.equal(utils.derivePreset(utils.presetValues("share-compatible")), "share-compatible");
    assert.equal(utils.derivePreset(utils.presetValues("efficient-archive")), "efficient-archive");
});

test("selects a supported preset fallback without crossing an explicit backend", () => {
    const native = backend(true, "succeeded", ["av1", "av1_hdr"]);
    const flatpak = backend(true, "succeeded", ["h264"]);

    assert.deepEqual({ ...utils.fallbackSelection("auto", native, flatpak, false) }, {
        backend: "native",
        codec: "av1"
    });
    assert.deepEqual({ ...utils.fallbackSelection("flatpak", native, flatpak, false) }, {
        backend: "flatpak",
        codec: "h264"
    });
});

test("preset degradation warnings are emitted once per backend and codec change", () => {
    const warned = {};

    assert.equal(utils.markPresetDegradationWarning(warned, "native", "h264", "av1"), true);
    assert.equal(utils.markPresetDegradationWarning(warned, "native", "h264", "av1"), false);
    assert.equal(utils.markPresetDegradationWarning(warned, "flatpak", "h264", "av1"), true);
    assert.equal(utils.markPresetDegradationWarning(warned, "native", "hevc", "av1"), true);
});

test("manifest defaults match the share-compatible preset", () => {
    const manifest = JSON.parse(fs.readFileSync(path.join(pluginDirectory, "manifest.json"), "utf8"));
    const defaults = manifest.metadata.defaultSettings;
    const preset = utils.presetValues("share-compatible");

    for (const [key, value] of Object.entries(preset)) {
        assert.equal(defaults[key], value, `${key} should match the share-compatible preset`);
    }
});

test("builds a shell-free share-compatible native command", () => {
    const command = Array.from(utils.buildRecorderCommand({
        backend: "native",
        source: "portal",
        container: "mp4",
        postProcessing: "none",
        frameRate: "60",
        frameRateMode: "cfr",
        videoCodec: "h264",
        audioCodec: "aac",
        audioSource: "both",
        quality: "very_high",
        showCursor: true,
        colorRange: "limited",
        resolution: "original",
        restorePortalSession: false,
        output: "/tmp/a file;still-safe.mp4"
    }));

    assert.deepEqual(command, [
        "gpu-screen-recorder",
        "-w", "portal",
        "-c", "mp4",
        "-f", "60",
        "-fm", "cfr",
        "-k", "h264",
        "-ac", "aac",
        "-a", "default_output|default_input",
        "-q", "very_high",
        "-cursor", "yes",
        "-cr", "limited",
        "-o", "/tmp/a file;still-safe.mp4"
    ]);
});

test("crash-safe preset records MKV even if its final container is MP4", () => {
    const command = Array.from(utils.buildRecorderCommand({
        backend: "flatpak",
        source: "screen",
        container: "mp4",
        postProcessing: "remux-mp4",
        frameRate: "30",
        frameRateMode: "cfr",
        videoCodec: "h264",
        audioCodec: "aac",
        audioSource: "default_output",
        quality: "high",
        showCursor: false,
        colorRange: "limited",
        resolution: "1920x1080",
        restorePortalSession: true,
        output: "/tmp/capture.mkv"
    }));

    assert.equal(command[0], "flatpak");
    assert.deepEqual(command.slice(command.indexOf("-c"), command.indexOf("-c") + 2), ["-c", "mkv"]);
    assert.deepEqual(command.slice(command.indexOf("-fm"), command.indexOf("-fm") + 2), ["-fm", "cfr"]);
    assert.equal(command.at(-1), "/tmp/capture.mkv");
});

test("keeps recording and final extensions synchronized with their containers", () => {
    assert.equal(utils.recordingContainer("mp4", "none"), "mp4");
    assert.equal(utils.recordingContainer("mp4", "remux-mp4"), "mkv");
    assert.equal(utils.replaceExtension("/tmp/capture.mkv", "mp4"), "/tmp/capture.mp4");
    assert.equal(utils.replaceExtension("/tmp/folder.with.dot/capture", ".mkv"), "/tmp/folder.with.dot/capture.mkv");
    assert.equal(utils.fileUri("/tmp/a file#1.mkv"), "file:///tmp/a%20file%231.mkv");
});

test("builds the required lossless remux command without shell parsing", () => {
    assert.deepEqual(Array.from(utils.buildRemuxCommand(
        "/tmp/source file.mkv",
        "/tmp/source file.mp4"
    )), [
        "ffmpeg", "-nostdin", "-v", "error", "-n",
        "-i", "/tmp/source file.mkv",
        "-map", "0", "-c", "copy", "-movflags", "+faststart",
        "/tmp/source file.mp4"
    ]);
});

test("accepts a validated MP4 with a non-empty video stream", () => {
    const probe = JSON.stringify({
        streams: [{ codec_type: "video", codec_name: "h264" }, { codec_type: "audio", codec_name: "aac" }],
        format: { format_name: "mov,mp4,m4a,3gp,3g2,mj2", duration: "9.5", size: "12345" }
    });
    assert.equal(utils.isValidRemuxProbe(probe), true);
});

test("rejects failed or incomplete remux probes so the MKV is preserved", () => {
    assert.equal(utils.isValidRemuxProbe(""), false);
    assert.equal(utils.isValidRemuxProbe("not json"), false);
    assert.equal(utils.isValidRemuxProbe(JSON.stringify({
        streams: [],
        format: { format_name: "mov,mp4", duration: "0", size: "0" }
    })), false);
});

test("allows deleting the MKV only after both remux and validation succeed", () => {
    const validProbe = JSON.stringify({
        streams: [{ codec_type: "video", codec_name: "h264" }],
        format: { format_name: "mov,mp4", duration: "1.25", size: "2048" }
    });

    assert.equal(utils.shouldRemoveRemuxSource(0, 0, validProbe), true);
    assert.equal(utils.shouldRemoveRemuxSource(1, 0, validProbe), false);
    assert.equal(utils.shouldRemoveRemuxSource(0, 1, validProbe), false);
    assert.equal(utils.shouldRemoveRemuxSource(0, 0, "{}"), false);
});
