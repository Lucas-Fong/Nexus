import Foundation
import NotchUsageCore

@MainActor
enum WebCaptureNavigationRecoveryPolicyTests {
    static func run() {
        TestCase.run("网页捕捉恢复策略：页面替换中断脚本时等待下一份文档") {
            TestCase.expectEqual(
                WebCaptureNavigationRecoveryPolicy.shouldAwaitNextDocument(
                    errorDomain: "WKErrorDomain",
                    errorCode: 4,
                    exceptionMessage: "Completion handler for function call is no longer reachable"
                ),
                true
            )
        }

        TestCase.run("网页捕捉恢复策略：普通脚本异常与其他域错误不无限重试") {
            TestCase.expectEqual(
                WebCaptureNavigationRecoveryPolicy.shouldAwaitNextDocument(
                    errorDomain: "WKErrorDomain",
                    errorCode: 4,
                    exceptionMessage: "TypeError: cannot read property of null"
                ),
                false
            )
            TestCase.expectEqual(
                WebCaptureNavigationRecoveryPolicy.shouldAwaitNextDocument(
                    errorDomain: "NSURLErrorDomain",
                    errorCode: -1009,
                    exceptionMessage: "Completion handler for function call is no longer reachable"
                ),
                false
            )
        }
    }
}
