import Foundation

/// Distinguishes a document replacement from an extractor defect. WebKit reports the former as
/// a JavaScript exception even though the next navigation can still contain a valid article.
public enum WebCaptureNavigationRecoveryPolicy {
    public static func shouldAwaitNextDocument(
        errorDomain: String,
        errorCode: Int,
        exceptionMessage: String
    ) -> Bool {
        errorDomain == "WKErrorDomain" &&
            errorCode == 4 &&
            exceptionMessage.localizedCaseInsensitiveContains("completion handler") &&
            exceptionMessage.localizedCaseInsensitiveContains("no longer reachable")
    }
}
