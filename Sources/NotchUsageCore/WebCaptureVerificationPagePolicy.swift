import Foundation

/// Keeps the bounded verification-page rules shared between the rendered DOM
/// inspection and its Swift-side regression tests.
public enum WebCaptureVerificationPagePolicy {
    private static let challengeStructureTokens = [
        "challenge", "captcha", "verification", "verify", "waf", "security-check", "security check"
    ]

    private static let challengeCopyTokens = [
        "security check", "verify you are human", "captcha", "安全检测", "人机验证", "当前网络环境",
        "环境异常", "完成验证后即可继续访问"
    ]

    public static func isVerificationInterstitial(pageDescriptors: String, pageText: String) -> Bool {
        let descriptors = pageDescriptors.lowercased()
        let content = pageText.lowercased()
        let hasChallengeStructure = challengeStructureTokens.contains { descriptors.contains($0) }
        let hasChallengeCopy = challengeCopyTokens.contains { content.contains($0.lowercased()) }
        return (hasChallengeStructure && content.count < 2_500) || (hasChallengeCopy && content.count < 1_500)
    }

    /// A JavaScript regex literal built from the same copy tokens that the
    /// Swift policy exercises, so rendered-page detection cannot drift.
    public static var javaScriptChallengeCopyRegularExpression: String {
        let alternatives = challengeCopyTokens
            .map(NSRegularExpression.escapedPattern(for:))
            .joined(separator: "|")
        return "/(?:\(alternatives))/i"
    }

    public static let javaScriptInspectionBody = """
    return (() => {
      const content = (document.body?.innerText || '').replace(/\\s+/g, ' ').trim();
      const pageDescriptors = Array.from(document.querySelectorAll('[id],[class]'))
        .slice(0, 300)
        .map(element => String(element.id || '') + ' ' + String(element.className || ''))
        .join(' ');
      const hasChallengeStructure = /(?:challenge|captcha|verification|verify|waf|security[-_ ]?check)/i.test(pageDescriptors);
      const hasChallengeCopy = \(javaScriptChallengeCopyRegularExpression).test(content);
      return (hasChallengeStructure && content.length < 2_500) || (hasChallengeCopy && content.length < 1_500);
    })()
    """
}
