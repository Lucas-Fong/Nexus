import Foundation
import NotchUsageCore

@MainActor
enum CollectionQACampaignTests {
    static func run() {
        TestCase.run("收藏 QA：国内第二批候选不复用上一批站点，且可覆盖十个成功样本") {
            let campaign = CollectionQACampaign.resolve(environmentValue: "domestic-2")
            let candidates = campaign.candidates
            let baselineHosts = Set(CollectionQACampaign.baseline.candidates.compactMap { $0.url.host })
            let domesticHosts = candidates.compactMap { $0.url.host }

            TestCase.expectEqual(campaign, .domesticSecond)
            TestCase.expectEqual(candidates.count >= 10, true)
            TestCase.expectEqual(Set(domesticHosts).count, domesticHosts.count)
            TestCase.expectEqual(domesticHosts.contains(where: baselineHosts.contains), false)
        }

        TestCase.run("收藏 QA：未知活动标识安全回退到基准候选") {
            TestCase.expectEqual(
                CollectionQACampaign.resolve(environmentValue: "unexpected-value"),
                .baseline
            )
        }

        TestCase.run("收藏 QA：第三轮覆盖二十个未验证的常用站点") {
            let campaign = CollectionQACampaign.resolve(environmentValue: "domestic-3")
            let candidates = campaign.candidates
            let hosts = candidates.compactMap { $0.url.host?.lowercased() }
            let verifiedHosts: Set<String> = [
                "sspai.com", "i.ifeng.com", "news.qq.com",
                "www.nbd.com.cn", "www.bjnews.com.cn", "www.yicai.com", "www.geekpark.net",
                "www.oschina.net", "www.donews.com", "www.news.cn", "news.gmw.cn",
                "www.jianshu.com", "news.zol.com.cn"
            ]

            TestCase.expectEqual(campaign.identifier, "domestic-3")
            TestCase.expectEqual(candidates.count, 20)
            TestCase.expectEqual(Set(hosts).count, 20)
            TestCase.expectEqual(hosts.contains(where: verifiedHosts.contains), false)
        }
    }
}
