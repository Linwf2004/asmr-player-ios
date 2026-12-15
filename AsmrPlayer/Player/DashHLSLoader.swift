import Foundation
import AVFoundation

/// AVPlayer cannot progressively play Bilibili's DASH audio file (a single
/// fragmented MP4; its progressive reader ignores the sidx index and scans
/// the whole file before starting). This loader converts the DASH stream to
/// HLS on the fly: it parses the sidx segment index, generates an m3u8 with
/// one fMP4 segment per fragment, and serves init/segment byte ranges from
/// the Bilibili CDN through AVAssetResourceLoader.
final class DashHLSLoader: NSObject, AVAssetResourceLoaderDelegate {
    struct Segment {
        var offset: Int64
        var size: Int64
        var duration: Double
    }

    private let remoteURL: URL
    private let headers: [String: String]
    private let initRange: ClosedRange<Int64>
    private let indexRange: ClosedRange<Int64>

    private var playlistData = Data()
    private var segments: [Segment] = []
    private let queue = DispatchQueue(label: "asmr.dash-hls-loader")

    init(remoteURL: URL, headers: [String: String],
         initRange: ClosedRange<Int64>, indexRange: ClosedRange<Int64>) {
        self.remoteURL = remoteURL
        self.headers = headers
        self.initRange = initRange
        self.indexRange = indexRange
    }

    /// Fetch and parse the sidx index, then return an HLS asset for AVPlayer.
    func makeAsset() async throws -> AVURLAsset {
        let indexData = try await fetchRange(start: indexRange.lowerBound, end: indexRange.upperBound)
        segments = try Self.parseSidx(indexData, firstSegmentOffset: indexRange.upperBound + 1)
        guard !segments.isEmpty else { throw AppError.message("音频分片索引为空") }
        playlistData = Data(makePlaylist().utf8)
        let url = URL(string: "asmrhls://playlist.m3u8")!
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    private func makePlaylist() -> String {
        // Segments must be real https URLs: AVFoundation refuses HLS media
        // segments on a custom scheme (CoreMediaErrorDomain -12881,
        // "custom url not redirect"). Only the playlist itself is served
        // through the resource loader; init/segments use EXT-X-BYTERANGE
        // against the Bilibili CDN file directly (CDN allows AVPlayer's
        // user agent without a Referer).
        let target = Int(ceil(segments.map(\.duration).max() ?? 6))
        let initLength = initRange.upperBound - initRange.lowerBound + 1
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(max(target, 1))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\"\(remoteURL.absoluteString)\",BYTERANGE=\"\(initLength)@\(initRange.lowerBound)\""
        ]
        for segment in segments {
            lines.append(String(format: "#EXTINF:%.3f,", segment.duration))
            lines.append("#EXT-X-BYTERANGE:\(segment.size)@\(segment.offset)")
            lines.append(remoteURL.absoluteString)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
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

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url else { return false }
        Task {
            do {
                try await fulfill(loadingRequest, url: url)
                loadingRequest.finishLoading()
            } catch {
                loadingRequest.finishLoading(with: error)
            }
        }
        return true
    }

    private func fulfill(_ loadingRequest: AVAssetResourceLoadingRequest, url: URL) async throws {
        let resource: (data: Data?, range: ClosedRange<Int64>?, contentType: String)
        switch url.host {
        case "playlist.m3u8":
            resource = (playlistData, nil, "public.m3u-playlist")
        case "init.m4s":
            resource = (nil, initRange, "public.mpeg-4")
        case "segment":
            let name = url.lastPathComponent.replacingOccurrences(of: ".m4s", with: "")
            guard let index = Int(name), segments.indices.contains(index) else {
                throw AppError.message("音频分片不存在")
            }
            let segment = segments[index]
            resource = (nil, segment.offset...(segment.offset + segment.size - 1), "public.mpeg-4")
        default:
            throw AppError.message("未知播放资源")
        }

        let totalLength: Int64
        if let data = resource.data {
            totalLength = Int64(data.count)
        } else if let range = resource.range {
            totalLength = range.upperBound - range.lowerBound + 1
        } else {
            totalLength = 0
        }

        if let info = loadingRequest.contentInformationRequest {
            info.contentType = resource.contentType
            info.contentLength = totalLength
            info.isByteRangeAccessSupported = true
        }

        guard let dataRequest = loadingRequest.dataRequest else { return }
        let requestedOffset = dataRequest.requestedOffset
        let length: Int64
        if dataRequest.requestsAllDataToEndOfResource {
            length = totalLength - requestedOffset
        } else {
            length = Int64(dataRequest.requestedLength)
        }
        guard length > 0, requestedOffset < totalLength else { return }
        let endOffset = min(requestedOffset + length, totalLength)

        if let data = resource.data {
            dataRequest.respond(with: data.subdata(in: Int(requestedOffset)..<Int(endOffset)))
        } else if let range = resource.range {
            let chunk = try await fetchRange(start: range.lowerBound + requestedOffset,
                                             end: range.lowerBound + endOffset - 1)
            dataRequest.respond(with: chunk)
        }
    }
}
