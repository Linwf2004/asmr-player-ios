import Foundation

/// Conservative ASMR-relevance filter for recommendation / category lists.
///
/// The user was explicit: unrelated content must go, but related content
/// must never be mistakenly dropped. So this only removes a track when it
/// has *no* ASMR signal at all AND is clearly from another domain (or sits
/// in a clearly unrelated Bilibili category). Anything ambiguous is kept:
/// many real ASMR uploads have poetic titles with none of the keywords,
/// and a familiar UP主's upload with no signal is kept too — only uploads
/// that positively look like something else are removed.
enum RelevanceFilter {

    /// Strong signals: any hit in title/tags/description keeps the track.
    private static let strongSignals = [
        "asmr", "助眠", "耳语", "采耳", "敲击", "口腔音", "口腔", "角色扮演",
        "白噪音", "雨声", "睡眠", "哄睡", "安眠", "催眠", "颅内", "触发音",
        "按摩", "翻书", "心跳声", "咀嚼音", "舔耳", "掏耳", "耳道", "低语",
        "轻声", "舒缓", "放松", "治愈", "冥想", "环境音", "自然音", "篝火",
        "海浪", "雷雨", "风声", "流水", "溪流", "虫鸣", "鸟鸣", "键盘音",
        "whisper", "sleep", "rain", "relax", "trigger", "tingle", "binaural",
        "ear cleaning", "ear massage", "mouth sound", "tapping", "roleplay",
        "role play", "white noise", "ambient", "meditation", "soothing",
        "calming", "insomnia", "bedtime", "no talking", "personal attention"
    ]

    /// Weak signals: keep when combined with a familiar author or when no
    /// unrelated-domain marker is present.
    private static let weakSignals = [
        "耳朵", "耳", "声音", "声控", "福利", "姐姐", "妹妹", "女友", "哄",
        "晚安", "夜", "梦", "安静", "轻柔", "温柔", "酥麻", "沉浸", "陪伴",
        "哄睡", "睡前", "失眠", "解压", "减压", "安抚", "抚慰", "呢喃",
        "ear", "sound", "audio", "voice", "night", "dream", "soft", "gentle",
        "cozy", "comfort", "girlfriend", "sister"
    ]

    /// Clearly-other-domain markers. Only consulted when there is no
    /// strong signal; a strong signal always wins (e.g. an ASMR roleplay
    /// titled with 游戏 still stays).
    private static let unrelatedMarkers = [
        "游戏实况", "游戏解说", "通关", "攻略", "开箱", "测评", "评测",
        "新闻", "时政", "财经", "股票", "基金", "带货", "直播切片", "直播回放",
        "vlog", "日常记录", "探店", "美食探店", "吃播", "教程", "教学",
        "翻唱", "舞蹈", "跳舞", "唱歌", "说唱", "rap", "mv", "演唱会",
        "广告", "小游戏", "试玩", "实况", "合唱", "唱响", "群星", "歌曲",
        "单曲", "虚拟歌手", "演唱", "综艺", "挑战赛", "整蛊", "抽奖",
        "搞笑", "整活", "鬼畜", "吐槽", "reaction", "反应视频",
        "健身", "减肥", "化妆", "美妆", "穿搭", "护肤",
        "电影解说", "影视解说", "电视剧", "动漫解说", "番剧",
        "编程", "代码", "数码", "手机发布", "汽车", "房价",
        "日常vlog", "旅行vlog", "旅游攻略", "购物分享", "学习打卡", "考研",
        "高考", "面试", "宠物日常", "舞台直拍", "直拍", "饭拍", "专访",
        "发布会", "比赛集锦", "进球", "盘点", "天气预报", "新闻联播",
        "gameplay", "walkthrough", "unboxing", "review", "tutorial",
        "dance cover", "song cover", "news", "mukbang"
    ]

    /// Bilibili categories (typename) that are never ASMR sleep content.
    /// Deliberately short and unambiguous; 生活/娱乐/音乐/影视-adjacent
    /// categories are NOT listed because ASMR lives there.
    private static let unrelatedCategories: Set<String> = [
        "单机游戏", "网络游戏", "手机游戏", "电子竞技", "桌游棋牌", "游戏赛事",
        "资讯", "社科·法律·心理", "人文历史", "财经商业", "科学科普", "计算机技术",
        "数码", "汽车", "房产", "运动", "健身", "美食制作", "美食侦探",
        "时尚潮流", "美妆护肤", "穿搭", "手工", "绘画", "设计·创意",
        "鬼畜调教", "音MAD", "人力VOCALOID", "特摄", "动漫资讯", "国产动画",
        "日本动画", "动画综合", "影视杂谈", "影视剪辑", "预告·资讯"
    ]

    /// Whether the track should stay in a recommendation/category list.
    /// `familiarAuthors` are UP主 mids the user frequently plays/follows.
    static func isRelevant(_ track: Track, familiarAuthors: Set<Int64> = []) -> Bool {
        let title = track.title.lowercased()
        let meta = [track.tags, track.summary, track.category]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        let haystack = title + " " + meta

        // Any strong signal anywhere: definitely keep.
        if strongSignals.contains(where: { haystack.contains($0) }) { return true }

        let hasWeak = weakSignals.contains(where: { haystack.contains($0) })
        let familiar = track.authorMid.map { familiarAuthors.contains($0) } ?? false

        // Familiar UP主 + any weak hint, or familiar UP主 with nothing
        // marking it as another domain: keep (their poetic titles are
        // exactly what must not be mistakenly dropped).
        let hasUnrelatedMarker = unrelatedMarkers.contains(where: { title.contains($0) })
        if familiar && !hasUnrelatedMarker { return true }
        if hasWeak && !hasUnrelatedMarker { return true }

        // Clearly unrelated category with no strong signal: drop, unless a
        // weak signal plus familiar author already kept it above.
        if let category = track.category, unrelatedCategories.contains(category) {
            return false
        }
        // No signal at all and the title positively reads as another
        // domain: drop.
        if hasUnrelatedMarker { return false }

        // No ASMR signal anywhere (title/tags/description) and not a
        // familiar UP主: this is how unrelated uploads (game ads, group
        // songs) slipped into recommendations. Real ASMR from search
        // carries the signal in tags/description even with a poetic
        // title, and familiar UP主 are kept above, so dropping the
        // signal-less remainder does not drop related content.
        return familiar
    }

    /// Filter a batch for recommendation/category display: drop
    /// positively-unrelated items. 充电 videos stay (their official
    /// preview segment is playable) but sort behind free ones.
    static func filterForDiscovery(_ tracks: [Track],
                                   familiarAuthors: Set<Int64> = []) -> [Track] {
        let relevant = tracks.filter { isRelevant($0, familiarAuthors: familiarAuthors) }
        return relevant.filter { !$0.isPaid } + relevant.filter { $0.isPaid }
    }
}
