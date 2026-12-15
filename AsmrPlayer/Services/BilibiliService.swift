import Foundation
import CryptoKit

/// Bilibili web API client (unofficial; may break if Bilibili changes it).
/// Search and playurl use WBI signing, verified against the live API on 2026-12-15.
actor BilibiliService {
    static let shared = BilibiliService()

    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    private var cachedMixinKey: String?
    private var buvidCookie: String?
    private var mixinKeyFetchedAt: Date?

    private init() {}

    // MARK: - Public API

    struct SearchPage {
        var tracks: [Track]
        var page: Int
        var hasMore: Bool
    }

    func search(keyword: String, page: Int = 1, pageSize: Int = 20, order: String = "click") async throws -> SearchPage {
        let params: [String: String] = [
            "search_type": "video",
            "keyword": keyword,
            "order": order,
            "page": String(page),
            "page_size": String(pageSize)
        ]
        let url = try await signedURL(path: "/x/web-interface/wbi/search/type", params: params)
        let response: SearchResponse = try await get(url, referer: "https://search.bilibili.com/")
        guard response.code == 0, let data = response.data else {
            throw AppError.message("B站搜索失败：\(response.message ?? "code \(response.code)")")
        }
        let tracks = (data.result ?? []).compactMap { item -> Track? in
            guard let bvid = item.bvid, !bvid.isEmpty else { return nil }
            var pic = item.pic ?? ""
            if pic.hasPrefix("//") { pic = "https:" + pic }
            return Track(
                id: "bili-\(bvid)",
                source: .bilibili,
                title: Self.stripHTML(item.title ?? "无标题"),
                author: item.author ?? "未知UP主",
                coverURL: pic.isEmpty ? nil : pic,
                duration: Self.parseDuration(item.duration),
                playCount: item.play?.value,
                bvid: bvid,
                authorMid: item.mid?.value.map { Int64($0) },
                publishedAt: item.pubdate.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                category: item.typename,
                tags: item.tag,
                summary: item.description.map { Self.stripHTML($0) },
                // Search cards flag paid content directly:
                // is_charge_video = 充电专属， is_pay/badgepay = 付费标记.
                isCharge: (item.isChargeVideo?.value ?? 0) == 1
                    || (item.isPay?.value ?? 0) == 1
                    || item.badgepay == true
            )
        }
        let totalPages = data.numPages ?? page
        return SearchPage(tracks: tracks, page: page, hasMore: page < totalPages && !tracks.isEmpty)
    }

    func pages(bvid: String) async throws -> [BiliPage] {
        var components = URLComponents(string: "https://api.bilibili.com/x/player/pagelist")!
        components.queryItems = [URLQueryItem(name: "bvid", value: bvid)]
        let response: PagelistResponse = try await get(components.url!, referer: "https://www.bilibili.com/video/\(bvid)")
        guard response.code == 0, let data = response.data, !data.isEmpty else {
            throw AppError.message("获取分P失败：\(response.message ?? "code \(response.code)")")
        }
        return data.map {
            BiliPage(cid: $0.cid, page: $0.page ?? 1, part: $0.part ?? "P\($0.page ?? 1)", duration: $0.duration ?? 0)
        }
    }

    /// Whether a video is 充电专属/付费 and locked for this (logged-out)
    /// session, per the view API: is_upower_exclusive without
    /// is_upower_play, or UGC pay flags. List APIs already flag most paid
    /// videos; this is the playback-time backstop for the rest. Returns
    /// false on any error so a flaky check never blocks normal playback.
    /// This only identifies locked content; it does not bypass payment.
    func isChargeLocked(bvid: String) async -> Bool {
        var components = URLComponents(string: "https://api.bilibili.com/x/web-interface/view")!
        components.queryItems = [URLQueryItem(name: "bvid", value: bvid)]
        guard let url = components.url else { return false }
        let response: ViewResponse? = try? await get(url, referer: "https://www.bilibili.com/video/\(bvid)")
        guard let response, response.code == 0, let data = response.data else { return false }
        if data.isUpowerExclusive == true, data.isUpowerPlay != true { return true }
        if (data.rights?.ugcPay ?? 0) == 1 || (data.rights?.arcPay ?? 0) == 1 { return true }
        return false
    }

    struct AudioStream {
        var primary: URL
        var backups: [URL]
        var bandwidth: Int
        // DASH streams carry segment ranges for the HLS converter; direct
        // (durl) streams — how 充电 preview segments are often delivered —
        // have neither and are played as plain progressive files.
        var initRange: ClosedRange<Int64>?
        var indexRange: ClosedRange<Int64>?
        // Actual playable seconds when the API reports it (durl segment
        // lengths). For 充电 previews this is the preview length, NOT the
        // full video length playurl's timelength claims.
        var actualDuration: Double?
    }

    func audioStream(bvid: String, cid: Int64, quality: AudioQuality) async throws -> AudioStream {
        let params: [String: String] = [
            "bvid": bvid,
            "cid": String(cid),
            "fnval": "4048",
            "fourk": "1"
        ]
        let url = try await signedURL(path: "/x/player/wbi/playurl", params: params)
        let response: PlayURLResponse = try await get(url, referer: "https://www.bilibili.com/video/\(bvid)")
        guard response.code == 0, let data = response.data else {
            throw AppError.message("获取音频流失败：\(response.message ?? "code \(response.code)")")
        }
        // 充电-exclusive videos without payment return no DASH; playurl
        // instead hands out the official preview as durl segment(s).
        // Play exactly that preview — never anything beyond it.
        guard let audios = data.dash?.audio, !audios.isEmpty else {
            if let durl = data.durl, let first = durl.first,
               let primary = URL(string: first.url) {
                let backups = (first.backupUrl ?? []).compactMap { URL(string: $0) }
                let previewSeconds = durl.reduce(0.0) { $0 + Double($1.length ?? 0) / 1000 }
                return AudioStream(primary: primary, backups: backups, bandwidth: 0,
                                   initRange: nil, indexRange: nil,
                                   actualDuration: previewSeconds > 0 ? previewSeconds : nil)
            }
            throw AppError.message("暂无可播放的音频流")
        }
        let sorted = audios.sorted { ($0.bandwidth ?? 0) > ($1.bandwidth ?? 0) }
        let chosen = quality == .highest ? sorted.first! : sorted.last!
        // AVPlayer fetches HLS segments without a Referer. Some Bilibili CDN
        // hosts (bilivideo.com) reject that with 403, while the Akamai mirror
        // (akamaized.net) allows it, so prefer Akamai URLs when available.
        var urls = ([chosen.baseUrl] + (chosen.backupUrl ?? [])).compactMap { URL(string: $0) }
        urls.sort { ($0.host?.contains("akamaized.net") == true ? 0 : 1) < ($1.host?.contains("akamaized.net") == true ? 0 : 1) }
        guard let primary = urls.first else {
            throw AppError.message("音频流地址无效")
        }
        let backups = Array(urls.dropFirst())
        guard let initRange = Self.parseRange(chosen.segmentBase?.initialization),
              let indexRange = Self.parseRange(chosen.segmentBase?.indexRange) else {
            throw AppError.message("音频流缺少分片索引")
        }
        return AudioStream(primary: primary, backups: backups, bandwidth: chosen.bandwidth ?? 0,
                           initRange: initRange, indexRange: indexRange, actualDuration: nil)
    }

    func upProfile(mid: Int64) async throws -> UpProfile {
        let infoURL = try await signedURL(path: "/x/space/wbi/acc/info", params: ["mid": String(mid)])
        let info: AccInfoResponse = try await get(infoURL, referer: "https://space.bilibili.com/\(mid)")
        guard info.code == 0, let data = info.data else {
            throw AppError.message("获取博主资料失败：\(info.message ?? "code \(info.code)")")
        }
        var components = URLComponents(string: "https://api.bilibili.com/x/relation/stat")!
        components.queryItems = [URLQueryItem(name: "vmid", value: String(mid))]
        let stat: RelationStatResponse = try await get(components.url!, referer: "https://space.bilibili.com/\(mid)")
        return UpProfile(mid: mid,
                         name: data.name ?? "未知UP主",
                         faceURL: data.face.map { $0.hasPrefix("http://") ? "https://" + $0.dropFirst(7) : $0 },
                         sign: data.sign,
                         follower: stat.data?.follower ?? 0,
                         following: stat.data?.following ?? 0)
    }

    func upVideos(mid: Int64, page: Int = 1, order: UpVideoOrder = .pubdate,
                  authorName: String? = nil) async throws -> SearchPage {
        do {
            return try await arcSearch(mid: mid, page: page, order: order, withDmParams: false)
        } catch {
            // 412 / -352 risk control: refresh buvid cookies and retry with
            // the dm_img fingerprint params the web space page sends.
            buvidCookie = nil
            do {
                return try await arcSearch(mid: mid, page: page, order: order, withDmParams: true)
            } catch {
                // Last resort: keyword search filtered to this UP主.
                guard page == 1, let authorName, !authorName.isEmpty else { throw error }
                let result = try await search(keyword: authorName, page: 1, pageSize: 50)
                let mine = result.tracks.filter { $0.authorMid == mid }
                guard !mine.isEmpty else { throw error }
                return SearchPage(tracks: mine, page: 1, hasMore: false)
            }
        }
    }

    private func arcSearch(mid: Int64, page: Int, order: UpVideoOrder,
                           withDmParams: Bool) async throws -> SearchPage {
        var params: [String: String] = [
            "mid": String(mid),
            "pn": String(page),
            "ps": "30",
            "order": order.rawValue
        ]
        if withDmParams {
            params["dm_img_list"] = "[]"
            params["dm_img_str"] = Data("WebGL 1.0".utf8).base64EncodedString()
            params["dm_cover_img_str"] = Data("ANGLE".utf8).base64EncodedString()
            params["dm_img_inter"] = "{\"ds\":[],\"wh\":[0,0,0],\"of\":[0,0,0]}"
        }
        let url = try await signedURL(path: "/x/space/wbi/arc/search", params: params)
        let response: ArcSearchResponse = try await get(url, referer: "https://space.bilibili.com/\(mid)/video")
        guard response.code == 0, let data = response.data else {
            throw AppError.message("获取投稿列表失败：\(response.message ?? "code \(response.code)")")
        }
        let tracks = (data.list?.vlist ?? []).compactMap { item -> Track? in
            guard let bvid = item.bvid, !bvid.isEmpty else { return nil }
            var pic = item.pic ?? ""
            if pic.hasPrefix("//") { pic = "https:" + pic }
            if pic.hasPrefix("http://") { pic = "https://" + pic.dropFirst(7) }
            return Track(
                id: "bili-\(bvid)",
                source: .bilibili,
                title: Self.stripHTML(item.title ?? "无标题"),
                author: item.author ?? "未知UP主",
                coverURL: pic.isEmpty ? nil : pic,
                duration: Self.parseDuration(item.length),
                playCount: item.play?.value,
                bvid: bvid,
                authorMid: mid,
                publishedAt: item.created.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                category: nil,
                tags: nil,
                summary: item.description.map { Self.stripHTML($0) },
                // Space arc list flags 充电 uploads explicitly.
                isCharge: item.isChargingArc == true
                    || (item.elecArcType?.value ?? 0) == 1
                    || (item.isPay?.value ?? 0) == 1
            )
        }
        let total = data.page?.count ?? tracks.count
        let pageSize = data.page?.ps ?? 30
        return SearchPage(tracks: tracks, page: page,
                          hasMore: page * pageSize < total && !tracks.isEmpty)
    }

    // MARK: - WBI signing

    private func mixinKey() async throws -> String {
        if let cachedMixinKey, let mixinKeyFetchedAt,
           Date().timeIntervalSince(mixinKeyFetchedAt) < 3600 {
            return cachedMixinKey
        }
        let url = URL(string: "https://api.bilibili.com/x/web-interface/nav")!
        let response: NavResponse = try await get(url, referer: "https://www.bilibili.com/")
        guard let img = response.data?.wbiImg?.imgUrl,
              let sub = response.data?.wbiImg?.subUrl else {
            throw AppError.message("获取 B站签名 key 失败")
        }
        let orig = Self.fileStem(img) + Self.fileStem(sub)
        let table = [46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
                     27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
                     37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
                     22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52]
        let chars = Array(orig)
        guard chars.count > (table.max() ?? 0) else {
            throw AppError.message("B站签名 key 异常")
        }
        let mixin = String(table.prefix(32).map { chars[$0] })
        cachedMixinKey = mixin
        mixinKeyFetchedAt = Date()
        return mixin
    }

    private func signedURL(path: String, params: [String: String]) async throws -> URL {
        var all = params
        all["wts"] = String(Int(Date().timeIntervalSince1970))
        let mixin = try await mixinKey()
        let query = all.keys.sorted().map { key in
            "\(key)=\(Self.percentEncode(Self.filterValue(all[key] ?? "")))"
        }.joined(separator: "&")
        let digest = Insecure.MD5.hash(data: Data((query + mixin).utf8))
        let wRid = digest.map { String(format: "%02x", $0) }.joined()
        guard let url = URL(string: "https://api.bilibili.com\(path)?\(query)&w_rid=\(wRid)") else {
            throw AppError.message("请求地址无效")
        }
        return url
    }

    private static func filterValue(_ value: String) -> String {
        // WBI signing strips these characters from parameter values.
        value.filter { !"!'()*".contains($0) }
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func fileStem(_ urlString: String) -> String {
        let name = (urlString as NSString).lastPathComponent
        return (name as NSString).deletingPathExtension
    }

    // MARK: - HTTP

    /// Some space APIs reject requests without buvid cookies (-352 risk
    /// control); fetch and cache them once from the fingerprint endpoint.
    private func ensureBuvid() async {
        guard buvidCookie == nil else { return }
        var request = URLRequest(url: URL(string: "https://api.bilibili.com/x/frontend/finger/spi")!)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let spi = try? JSONDecoder().decode(SpiResponse.self, from: data),
              let b3 = spi.data?.b3 else { return }
        var cookie = "buvid3=\(b3)"
        if let b4 = spi.data?.b4 { cookie += "; buvid4=\(b4)" }
        buvidCookie = cookie
    }

    private func get<T: Decodable>(_ url: URL, referer: String) async throws -> T {
        await ensureBuvid()
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        if let buvidCookie {
            request.setValue(buvidCookie, forHTTPHeaderField: "Cookie")
        }
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppError.message("请求失败（HTTP \(http.statusCode)）")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Parsing helpers

    static func stripHTML(_ text: String) -> String {
        var result = ""
        var inTag = false
        for char in text {
            if char == "<" { inTag = true }
            else if char == ">" { inTag = false }
            else if !inTag { result.append(char) }
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func parseRange(_ text: String?) -> ClosedRange<Int64>? {
        guard let text else { return nil }
        let parts = text.split(separator: "-").compactMap { Int64($0) }
        guard parts.count == 2, parts[1] >= parts[0] else { return nil }
        return parts[0]...parts[1]
    }

    static func parseDuration(_ text: String?) -> Int? {
        guard let text, !text.isEmpty else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}

// MARK: - Response models (unknown fields ignored by Codable)

private struct FlexibleInt: Decodable {
    var value: Int?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = Int(double)
        } else if let string = try? container.decode(String.self) {
            value = Int(string)
        } else {
            value = nil
        }
    }
}

private struct NavResponse: Decodable {
    var code: Int
    var data: NavData?
    struct NavData: Decodable {
        var wbiImg: WbiImg?
        enum CodingKeys: String, CodingKey { case wbiImg = "wbi_img" }
    }
    struct WbiImg: Decodable {
        var imgUrl: String?
        var subUrl: String?
        enum CodingKeys: String, CodingKey {
            case imgUrl = "img_url"
            case subUrl = "sub_url"
        }
    }
}

private struct SearchResponse: Decodable {
    var code: Int
    var message: String?
    var data: SearchData?
    struct SearchData: Decodable {
        var result: [Item]?
        var numPages: Int?
        enum CodingKeys: String, CodingKey {
            case result
            case numPages = "numPages"
        }
    }
    struct Item: Decodable {
        var bvid: String?
        var title: String?
        var author: String?
        var pic: String?
        var duration: String?
        var play: FlexibleInt?
        var favorites: FlexibleInt?
        var pubdate: Int?
        var mid: FlexibleInt?
        var typename: String?
        var tag: String?
        var description: String?
        var isPay: FlexibleInt?
        var badgepay: Bool?
        var isChargeVideo: FlexibleInt?
        enum CodingKeys: String, CodingKey {
            case bvid, title, author, pic, duration, play, favorites, pubdate, mid
            case typename, tag, description, badgepay
            case isPay = "is_pay"
            case isChargeVideo = "is_charge_video"
        }
    }
}

private struct PagelistResponse: Decodable {
    var code: Int
    var message: String?
    var data: [PageItem]?
    struct PageItem: Decodable {
        var cid: Int64
        var page: Int?
        var part: String?
        var duration: Int?
    }
}

private struct PlayURLResponse: Decodable {
    var code: Int
    var message: String?
    var data: PlayData?
    struct PlayData: Decodable {
        var dash: Dash?
        var durl: [Durl]?
    }
    struct Durl: Decodable {
        var length: Int?    // milliseconds
        var url: String
        var backupUrl: [String]?
        enum CodingKeys: String, CodingKey {
            case length, url
            case backupUrl = "backup_url"
        }
    }
    struct Dash: Decodable {
        var audio: [Audio]?
    }
    struct Audio: Decodable {
        var id: Int?
        var bandwidth: Int?
        var mimeType: String?
        var baseUrl: String
        var backupUrl: [String]?
        var segmentBase: SegmentBase?
        enum CodingKeys: String, CodingKey {
            case id, bandwidth, mimeType, baseUrl, backupUrl
            case segmentBase = "SegmentBase"
        }
        struct SegmentBase: Decodable {
            var initialization: String?
            var indexRange: String?
            enum CodingKeys: String, CodingKey {
                case initialization = "Initialization"
                case indexRange
            }
        }
    }
}

private struct SpiResponse: Decodable {
    var data: SpiData?
    struct SpiData: Decodable {
        var b3: String?
        var b4: String?
        enum CodingKeys: String, CodingKey {
            case b3 = "b_3"
            case b4 = "b_4"
        }
    }
}

private struct AccInfoResponse: Decodable {
    var code: Int
    var message: String?
    var data: AccData?
    struct AccData: Decodable {
        var name: String?
        var face: String?
        var sign: String?
    }
}

private struct RelationStatResponse: Decodable {
    var code: Int
    var data: StatData?
    struct StatData: Decodable {
        var following: Int?
        var follower: Int?
    }
}

private struct ArcSearchResponse: Decodable {
    var code: Int
    var message: String?
    var data: ArcData?
    struct ArcData: Decodable {
        var list: ArcList?
        var page: ArcPage?
    }
    struct ArcList: Decodable {
        var vlist: [ArcItem]?
    }
    struct ArcPage: Decodable {
        var pn: Int?
        var ps: Int?
        var count: Int?
    }
    struct ArcItem: Decodable {
        var bvid: String?
        var title: String?
        var author: String?
        var pic: String?
        var length: String?
        var play: FlexibleInt?
        var created: Int?
        var description: String?
        var isPay: FlexibleInt?
        var elecArcType: FlexibleInt?
        var isChargingArc: Bool?
        enum CodingKeys: String, CodingKey {
            case bvid, title, author, pic, length, play, created, description
            case isPay = "is_pay"
            case elecArcType = "elec_arc_type"
            case isChargingArc = "is_charging_arc"
        }
    }
}

private struct ViewResponse: Decodable {
    var code: Int
    var data: ViewData?
    struct ViewData: Decodable {
        var isUpowerExclusive: Bool?
        var isUpowerPlay: Bool?
        var rights: Rights?
        enum CodingKeys: String, CodingKey {
            case rights
            case isUpowerExclusive = "is_upower_exclusive"
            case isUpowerPlay = "is_upower_play"
        }
    }
    struct Rights: Decodable {
        var ugcPay: Int?
        var arcPay: Int?
        enum CodingKeys: String, CodingKey {
            case ugcPay = "ugc_pay"
            case arcPay = "arc_pay"
        }
    }
}
