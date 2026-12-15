import Foundation
import TarnCore

/// For files macOS can't open (WebM, MKV, GIF). Uses the person's own ffmpeg if there is one.
enum FFmpeg {
    private static func tool(_ name: String) -> String? {
        ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + name }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isInstalled: Bool { tool("ffmpeg") != nil && tool("ffprobe") != nil }

    enum Result { case converted, rewrapped }

    private struct Probe: Decodable {
        struct Stream: Decodable {
            var codec_name: String?
            var width: Int?
            var height: Int?
            var pix_fmt: String?
            var avg_frame_rate: String?
            var color_transfer: String?
            var color_primaries: String?
            var color_space: String?
        }
        struct Format: Decodable { var duration: String? }
        var streams: [Stream]
        var format: Format?
    }

    /// Converts `source` into `output`. H.264 and HEVC are only put in a container macOS can
    /// open (`rewrapped`), so the normal import can take over without losing quality here.
    static func convert(_ source: URL, quality: Quality, to output: URL,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> Result {
        guard let ffmpeg = tool("ffmpeg"), let ffprobe = tool("ffprobe") else { throw ImportError.conversion }
        let json = try await run(ffprobe, [
            "-v", "error", "-select_streams", "v:0", "-of", "json", "-show_entries",
            "stream=codec_name,width,height,pix_fmt,avg_frame_rate,color_transfer,color_primaries,color_space:format=duration",
            source.path])
        guard json.status == 0, let probe = try? JSONDecoder().decode(Probe.self, from: json.output) else {
            throw ImportError.unreadable
        }
        guard let stream = probe.streams.first, let width = stream.width, let height = stream.height,
              width > 0, height > 0 else { throw ImportError.noVideo }
        let duration = probe.format?.duration.flatMap(Double.init) ?? 0
        let start = ["-nostdin", "-y", "-v", "error", "-progress", "pipe:1", "-i", source.path,
                     "-map", "0:v:0", "-an", "-sn", "-dn", "-map_metadata", "-1"]
        let report: @Sendable (String) -> Void = { line in
            guard duration > 0, line.hasPrefix("out_time_us="), let time = Double(line.dropFirst(12)) else { return }
            progress(min(1, max(0, time / 1_000_000 / duration)))
        }

        if let codec = stream.codec_name, codec == "hevc" || codec == "h264" {
            let copied = try await run(ffmpeg, start + [
                "-c:v", "copy", "-tag:v", codec == "hevc" ? "hvc1" : "avc1", "-f", "mov", output.path], onLine: report)
            if copied.status == 0 { return .rewrapped }
        }

        let isHDR = stream.color_transfer == "arib-std-b67" || stream.color_transfer == "smpte2084"
        let parts = (stream.avg_frame_rate ?? "").split(separator: "/").compactMap { Double($0) }
        let rate = parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : 30
        var filters: [String] = []
        if rate > quality.maxFrameRate * 1.02 {
            var kept = rate / (rate / (quality.maxFrameRate * 1.02)).rounded(.up)
            if kept < 23.9 { kept = quality.maxFrameRate }
            filters.append("fps=\(kept)")
        }
        // Fit inside the limits in either orientation, never larger than the source. The size
        // expressions run after ffmpeg has turned the picture upright.
        let long = quality.maxLongSide, short = quality.maxShortSide
        let scale = "min(1\\,min(\(long)/max(iw\\,ih)\\,\(short)/min(iw\\,ih)))"
        let matrix = isHDR ? "" : ":out_color_matrix=bt709:out_range=tv"
        filters.append("scale=w='max(2\\,2*round(iw*\(scale)/2))':h='max(2\\,2*round(ih*\(scale)/2))'\(matrix)")
        filters.append("setsar=1")
        filters.append("format=\(isHDR ? "p010le" : "nv12")")

        // Tags the frames themselves; tags given to the encoder lose to the frames' own.
        filters.append(isHDR
            ? "setparams=color_primaries=\(stream.color_primaries ?? "bt2020"):color_trc=\(stream.color_transfer ?? "arib-std-b67"):colorspace=\(stream.color_space ?? "bt2020nc")"
            : "setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709")

        let fit = min(1, Double(long) / Double(max(width, height)), Double(short) / Double(min(width, height)))
        let frames = min(rate, quality.maxFrameRate)
        let bitRate = Double(width * height) * fit * fit * 0.1 * 30 * pow(max(frames, 10) / 30, 0.6) * (isHDR ? 1.25 : 1)
        let result = try await run(ffmpeg, start + [
            "-vf", filters.joined(separator: ","), "-c:v", "hevc_videotoolbox", "-allow_sw", "1",
            "-profile:v", isHDR ? "main10" : "main", "-b:v", String(Int(max(bitRate, 1_000_000))),
            "-bf", "0", "-tag:v", "hvc1", "-fps_mode", "vfr", "-avoid_negative_ts", "make_zero",
            "-f", "mov", output.path], onLine: report)
        guard result.status == 0 else {
            throw result.errorText.contains("No space left") ? ImportError.diskFull : ImportError.unreadable
        }
        return .converted
    }

    // MARK: - Process

    private struct Output { var status: Int32; var output: Data; var errorText: String }

    /// Runs a tool, streaming its output line by line. Cancelling the task stops the tool.
    private static func run(_ path: String, _ arguments: [String],
                            onLine: (@Sendable (String) -> Void)? = nil) async throws -> Output {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let result: Output = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // `waitUntilExit` can miss an exit seen on another thread and wait for ever; the
                // handler can't.
                let group = DispatchGroup()
                group.enter()
                process.terminationHandler = { _ in group.leave() }
                do { try process.run() } catch {
                    group.leave()
                    return continuation.resume(throwing: ImportError.conversion)
                }
                // Both pipes are drained at once, so a chatty tool can't fill one and stall.
                var errors = Data(), collected = Data()
                DispatchQueue.global(qos: .userInitiated).async(group: group) {
                    while case let chunk = err.fileHandleForReading.availableData, !chunk.isEmpty {
                        if errors.count < 16_384 { errors.append(chunk) }
                    }
                }
                DispatchQueue.global(qos: .userInitiated).async(group: group) {
                    while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                        if let onLine {
                            for line in String(decoding: chunk, as: UTF8.self).split(separator: "\n") { onLine(String(line)) }
                        } else {
                            collected.append(chunk)
                        }
                    }
                }
                group.notify(queue: .global(qos: .userInitiated)) {
                    continuation.resume(returning: Output(status: process.terminationStatus, output: collected,
                                                          errorText: String(decoding: errors, as: UTF8.self)))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        return result
    }
}
