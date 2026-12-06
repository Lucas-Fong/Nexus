import Foundation

public struct CollectionQACandidate: Equatable, Sendable {
    public let name: String
    public let url: URL

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
    }
}

/// Explicit candidate sets for an opt-in end-to-end collection release check.
/// The second domestic campaign deliberately uses different hosts from the baseline set so
/// passing the first run cannot mask host-specific regressions.
public enum CollectionQACampaign: Equatable, Sendable {
    case baseline
    case domesticSecond
    case domesticThird

    public static func resolve(environmentValue: String?) -> Self {
        switch environmentValue {
        case "domestic-2":
            .domesticSecond
        case "domestic-3":
            .domesticThird
        default:
            .baseline
        }
    }

    public var identifier: String {
        switch self {
        case .baseline:
            "baseline"
        case .domesticSecond:
            "domestic-2"
        case .domesticThird:
            "domestic-3"
        }
    }

    public var candidates: [CollectionQACandidate] {
        switch self {
        case .baseline:
            [
                .init(name: "少数派", url: URL(string: "https://sspai.com/post/111216")!),
                .init(name: "36Kr", url: URL(string: "https://36kr.com/p/3976899911833478")!),
                .init(name: "凤凰网", url: URL(string: "https://i.ifeng.com/c/8viD5NKFzAY")!),
                .init(name: "搜狐", url: URL(string: "https://www.sohu.com/a/1058598655_115831")!),
                .init(name: "新浪财经", url: URL(string: "https://finance.sina.com.cn/jjxw/2026-05-27/doc-inhziqxq9291575.shtml")!),
                .init(name: "CSDN", url: URL(string: "https://blogdev.blog.csdn.net/article/details/159927751")!),
                .init(name: "掘金", url: URL(string: "https://aicoding.juejin.cn/post/6952060423759724581")!),
                .init(name: "GitHub Docs", url: URL(string: "https://docs.github.com/en/get-started/start-your-journey/about-github-and-git")!),
                .init(name: "MDN", url: URL(string: "https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/article")!),
                .init(name: "维基百科", url: URL(string: "https://en.wikipedia.org/wiki/Web_scraping")!),
                .init(name: "Cloudflare", url: URL(string: "https://www.cloudflare.com/learning/bots/what-is-a-bot/")!),
                .init(name: "W3C", url: URL(string: "https://www.w3.org/WAI/fundamentals/accessibility-intro/")!),
                .init(name: "Apple 支持", url: URL(string: "https://support.apple.com/guide/safari/welcome/mac")!),
                .init(name: "澎湃新闻", url: URL(string: "https://www.thepaper.cn/finance")!)
            ]

        case .domesticSecond:
            [
                .init(name: "IT之家", url: URL(string: "https://lapin.ithome.com/html/digi/1018157.htm")!),
                .init(name: "界面新闻", url: URL(string: "https://www.jiemian.com/article/15241193.html")!),
                .init(name: "每日经济新闻", url: URL(string: "https://www.nbd.com.cn/articles/2026-10-26/4618709.html")!),
                .init(name: "新京报", url: URL(string: "https://www.bjnews.com.cn/detail/1792997669169776.html")!),
                .init(name: "中国新闻网", url: URL(string: "https://www.chinanews.com.cn/gn/2026/10-26/10721043.shtml")!),
                .init(name: "第一财经", url: URL(string: "https://www.yicai.com/news/103153967.html")!),
                .init(name: "极客公园", url: URL(string: "https://www.geekpark.net/news/372196")!),
                .init(name: "开源中国", url: URL(string: "https://www.oschina.net/news/502231")!),
                .init(name: "DoNews", url: URL(string: "https://www.donews.com/news/detail/1/6754291.html")!),
                .init(name: "新华网", url: URL(string: "https://www.news.cn/politics/20261026/3154ddc6df464205a41c82be09436c9f/c.html")!),
                .init(name: "光明网", url: URL(string: "https://news.gmw.cn/2026-10/27/content_39067237.htm")!),
                .init(name: "证券时报", url: URL(string: "https://www.stcn.com/article/detail/1890933.html")!),
                .init(name: "雷锋网", url: URL(string: "https://www.leiphone.com/special/523/202610/6ad9c01386c82.html")!),
                .init(name: "爱范儿", url: URL(string: "https://www.ifanr.com/1684619")!),
                .init(name: "品玩", url: URL(string: "https://www.pingwest.com/a/318781")!),
                .init(name: "简书", url: URL(string: "https://www.jianshu.com/p/63837909ca2b")!),
                .init(name: "博客园", url: URL(string: "https://www.cnblogs.com/hugogoos/p/23446857")!),
                .init(name: "中关村在线", url: URL(string: "https://news.zol.com.cn/1265/12653552.html")!),
                .init(name: "太平洋电脑网", url: URL(string: "https://www.pconline.com.cn/focus/2184/21841920.html")!),
                .init(name: "机核网", url: URL(string: "https://www.gcores.com/articles/221356")!),
                .init(name: "V2EX", url: URL(string: "https://www.v2ex.com/t/1251768")!),
                .init(name: "站长之家", url: URL(string: "https://www.chinaz.com/2026/0512/1751682.shtml")!),
                .init(name: "经济观察网", url: URL(string: "https://www.eeo.com.cn/2026/1026/1075804.shtml")!),
                .init(name: "创业邦", url: URL(string: "https://www.cyzone.cn/article/849654.html")!)
            ]

        case .domesticThird:
            [
                // Keep the sites that have failed earlier in the release cycle in this campaign.
                // They are deliberate regression cases, rather than candidates to silently skip.
                .init(name: "微信公众号", url: URL(string: "https://mp.weixin.qq.com/s/zXZCXR9GuHa6iLrAnCma2A")!),
                .init(name: "36Kr", url: URL(string: "https://36kr.com/p/3976899911833478")!),
                .init(name: "新浪财经", url: URL(string: "https://finance.sina.com.cn/jjxw/2026-05-27/doc-inhziqxq9291575.shtml")!),
                .init(name: "CSDN", url: URL(string: "https://blogdev.blog.csdn.net/article/details/159927751")!),
                .init(name: "搜狐", url: URL(string: "https://www.sohu.com/a/1058598655_115831")!),
                .init(name: "哔哩哔哩", url: URL(string: "https://www.bilibili.com/video/BV13MH56SEuG")!),
                .init(name: "虎嗅", url: URL(string: "https://www.huxiu.com/article/8173444.html")!),
                .init(name: "钛媒体", url: URL(string: "https://www.tmtpost.com/nictation/8173444.html")!),
                .init(name: "观察者网", url: URL(string: "https://www.guancha.cn/CaiJing/2026_10_27_905800.shtml")!),
                .init(name: "环球网", url: URL(string: "https://china.huanqiu.com/article/4TmJamusIpG")!),
                .init(name: "网易新闻", url: URL(string: "https://www.163.com/dy/article/KTJUKJIV05346RC6.html")!),
                .init(name: "央视网", url: URL(string: "https://news.cctv.com/2026/10/27/ARTIcHb07xpE1yZhxD7Dx4o7261027.shtml")!),
                .init(name: "人民网", url: URL(string: "https://ah.people.com.cn/n2/2026/1027/c227131-41733418.html")!),
                .init(name: "中国日报", url: URL(string: "https://www.chinadaily.com.cn/a/202610/26/WS6ade82b7e4b06d4aa0564af0.html")!),
                .init(name: "中国青年网", url: URL(string: "https://book.youth.cn/zx/202610/t20261027_16935678.htm")!),
                .init(name: "21 财经", url: URL(string: "https://m.21jingji.com/article/20261023/herald/88ad88cfe45747c2f185b7921b06b4d6.html")!),
                .init(name: "中国经济网", url: URL(string: "https://www.ce.cn/cysc/newmain/yc/jsxw/202610/t20261027_3272333.shtml")!),
                .init(name: "财新", url: URL(string: "https://china.caixin.com/2026-10-27/102497831.html")!),
                .init(name: "中国新闻网", url: URL(string: "https://www.chinanews.com.cn/cj/2026/10-27/10721730.shtml")!),
                .init(name: "澎湃新闻", url: URL(string: "https://www.thepaper.cn/newsDetail_forward_34344391")!)
            ]
        }
    }
}
