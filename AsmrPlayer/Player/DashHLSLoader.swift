import Foundation
import AVFoundation
import Network

/// AVPlayer cannot progressively play Bilibili's DASH audio file (a single
/// fragmented MP4; its progressive reader ignores the sidx index and scans
/// the whole file before starting), and HLS segments cannot use a custom
/// scheme (CoreMediaErrorDomain -12881) or go straight to the Bilibili CDN
/// (some CDN hosts 403 AVPlayer's header-less requests, and signed URLs can
/// be route/IP sensitive behind a proxy like Loon).
///
/// So this loader runs a tiny loopback HTTP server: it parses the sidx
/// segment index, generates an HLS playlist pointing at 127.0.0.1, and
/// proxies init/segment byte ranges from the CDN with proper Referer/UA
/// headers through URLSession (the same route as the API requests).
final class DashHLSLoader {
    struct Segment {
        var offset: Int64
        var size: Int64
        var duration: Double
    }

    private let remoteURL: URL
    private let headers: [String: String]
    private let initRange: ClosedRange<Int64>
    private let indexRange: ClosedRange<Int64>

    private var segments: [Segment] = []
    /// Sum of segment durations once the index is parsed — for a 充电
    /// preview delivered as DASH this is the preview length, which is
    /// shorter than the full video duration the API advertises.
    private(set) var totalDuration: Double = 0
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "asmr.dash-hls-proxy")

    init(remoteURL: URL, headers: [String: String],
         initRange: ClosedRange<Int64>, indexRange: ClosedRange<Int64>) {
        self.remoteURL = remoteURL
        self.headers = headers
        self.initRange = initRange
        self.indexRange = indexRange
    }

    deinit {
        listener?.cancel()
    }

    /// Fetch and parse the sidx index, start the loopback server, and return
    /// an HLS asset for AVPlayer.
    func makeAsset() async throws -> AVURLAsset {
        let indexData = try await fetchRange(start: indexRange.lowerBound, end: indexRange.upperBound)
        segments = try Self.parseSidx(indexData, firstSegmentOffset: indexRange.upperBound + 1)
        guard !segments.isEmpty else { throw AppError.message("音频分片索引为空") }
        totalDuration = segments.reduce(0) { $0 + $1.duration }
        let port = try await startServer()
        let url = URL(string: "http://127.0.0.1:\(port)/playlist.m3u8")!
        return AVURLAsset(url: url)
    }

    private func makePlaylist(port: UInt16) -> String {
        let target = Int(ceil(segments.map(\.duration).max() ?? 6))
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(max(target, 1))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\"http://127.0.0.1:\(port)/init.m4s\""
        ]
        for (index, segment) in segments.enumerated() {
            lines.append(String(format: "#EXTINF:%.3f,", segment.duration))
            lines.append("http://127.0.0.1:\(port)/segment/\(index).m4s")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Loopback HTTP server

    private func startServer() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: port)
                    } else {
                        continuation.resume(throwing: AppError.message("本地播放服务启动失败"))
                    }
                case .failed(let error):
                    resumed = true
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            Task {
                let response = await self.response(for: request)
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private func response(for request: String) async -> Data {
        let lines = request.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return httpResponse(status: 400, body: Data()) }
        let path = String(parts[1])
        let rangeHeader = lines.first { $0.lowercased().hasPrefix("range:") }
            .map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }

        do {
            if path == "/playlist.m3u8" {
                guard let port = listener?.port?.rawValue else {
                    return httpResponse(status: 500, body: Data())
                }
                return httpResponse(status: 200,
                                    body: Data(makePlaylist(port: port).utf8),
                                    contentType: "application/vnd.apple.mpegurl")
            }
            let range: ClosedRange<Int64>
            if path == "/init.m4s" {
                range = initRange
            } else if path.hasPrefix("/segment/") {
                let name = path.dropFirst("/segment/".count).replacingOccurrences(of: ".m4s", with: "")
                guard let index = Int(name), segments.indices.contains(index) else {
                    return httpResponse(status: 404, body: Data())
                }
                let segment = segments[index]
                range = segment.offset...(segment.offset + segment.size - 1)
            } else {
                return httpResponse(status: 404, body: Data())
            }

            let total = range.upperBound - range.lowerBound + 1
            var start: Int64 = 0
            var end: Int64 = total - 1
            var isPartial = false
            if let rangeHeader, rangeHeader.hasPrefix("bytes=") {
                let bounds = rangeHeader.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
                if bounds.count == 2 {
                    if let lo = Int64(bounds[0]) { start = lo }
                    if let hi = Int64(bounds[1]) { end = min(hi, total - 1) }
                    isPartial = true
                }
            }
            guard start <= end, start < total else {
                return httpResponse(status: 416, body: Data())
            }
            let body = try await fetchRange(start: range.lowerBound + start,
                                            end: range.lowerBound + end)
            return httpResponse(status: isPartial ? 206 : 200,
                                body: body,
                                contentType: "video/mp4",
                                contentRange: isPartial ? "bytes \(start)-\(end)/\(total)" : nil)
        } catch {
            return httpResponse(status: 502, body: Data())
        }
    }

    private func httpResponse(status: Int, body: Data,
                              contentType: String = "text/plain",
                              contentRange: String? = nil) -> Data {
        let reason = [200: "OK", 206: "Partial Content", 400: "Bad Request",
                      404: "Not Found", 416: "Range Not Satisfiable",
                      500: "Internal Server Error", 502: "Bad Gateway"][status] ?? "OK"
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Accept-Ranges: bytes\r\n"
        if let contentRange { header += "Content-Range: \(contentRange)\r\n" }
        header += "Connection: close\r\n\r\n"
        return Data(header.utf8) + body
    }

    // MARK: - sidx parsing

    static func parseSidx(_ data: Data, firstSegmentOffset: Int64) throws -> [Segment] {
        // data is exactly the sidx box (size + type + body).
        guard data.count > 8, String(bytes: data[4..<8], encoding: .ascii) == "sidx" else {
            throw AppError.message("音频分片索引格式异常")
        }
        let body = [UInt8](data.dropFirst(8))
        func u32(_ offset: Int) -> UInt32 {
            (UInt32(body[offset]) << 24) | (UInt32(body[offset + 1]) << 16)
                | (UInt32(body[offset + 2]) << 8) | UInt32(body[offset + 3])
        }
        func u64(_ offset: Int) -> UInt64 {
            (UInt64(u32(offset)) << 32) | UInt64(u32(offset + 4))
        }
        let version = body[0]
        let timescale = Double(u32(8))
        guard timescale > 0 else { throw AppError.message("音频分片索引格式异常") }
        var cursor: Int
        var firstOffset: Int64
        if version == 0 {
            firstOffset = Int64(u32(16))
            cursor = 20
        } else {
            firstOffset = Int64(u64(20))
            cursor = 28
        }
        guard body.count >= cursor + 4 else { throw AppError.message("音频分片索引格式异常") }
        let count = Int((UInt16(body[cursor + 2]) << 8) | UInt16(body[cursor + 3]))
        cursor += 4
        var offset = firstSegmentOffset + firstOffset
        var result: [Segment] = []
        for _ in 0..<count {
            guard body.count >= cursor + 12 else { break }
            let size = Int64(u32(cursor) & 0x7fff_ffff)
            let duration = Double(u32(cursor + 4)) / timescale
            result.append(Segment(offset: offset, size: size, duration: duration))
            offset += size
            cursor += 12
        }
        return result
    }

    // MARK: - Remote range fetching

    private func fetchRange(start: Int64, end: Int64) async throws -> Data {
        var request = URLRequest(url: remoteURL)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 206, http.statusCode != 200 {
            throw AppError.message("音频流请求失败（HTTP \(http.statusCode)）")
        }
        if (response as? HTTPURLResponse)?.statusCode == 200, start > 0 {
            // Server ignored Range; slice locally if we got the whole file head.
            let lo = Int(start), hi = Int(min(end, Int64(data.count - 1)))
            guard lo < data.count, hi >= lo else { throw AppError.message("音频流范围请求失败") }
            return data.subdata(in: lo..<(hi + 1))
        }
        return data
    }
}
